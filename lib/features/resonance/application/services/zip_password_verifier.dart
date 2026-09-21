import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';

enum ZipPasswordCheckStatus {
  notRequired,
  unchecked,
  checking,
  accepted,
  rejected,
  unsupported,
}

class ZipPasswordCheckResult {
  const ZipPasswordCheckResult(this.status);

  final ZipPasswordCheckStatus status;
}

/// 只读取 ZIP 加密头的密码预检器；不解压、不读取条目正文。
class ZipPasswordVerifier {
  static const _localHeaderSignature = 0x04034b50;
  static const _aesExtraFieldId = 0x9901;

  Future<ZipPasswordCheckResult> verify({
    required String zipPath,
    required String password,
  }) async {
    if (password.isEmpty) {
      return const ZipPasswordCheckResult(ZipPasswordCheckStatus.unchecked);
    }

    final header = _firstEncryptedHeader(zipPath);
    if (header == null) {
      return const ZipPasswordCheckResult(ZipPasswordCheckStatus.notRequired);
    }

    final file = await File(zipPath).open();
    try {
      await file.setPosition(header.localHeaderOffset);
      final local = await file.read(30);
      if (local.length != 30 || _u32(local, 0) != _localHeaderSignature) {
        return const ZipPasswordCheckResult(ZipPasswordCheckStatus.unsupported);
      }
      final flags = _u16(local, 6);
      final nameLength = _u16(local, 26);
      final extraLength = _u16(local, 28);
      final extra = await file.read(nameLength + extraLength);
      if (extra.length != nameLength + extraLength) {
        return const ZipPasswordCheckResult(ZipPasswordCheckStatus.unsupported);
      }
      final dataOffset =
          header.localHeaderOffset + 30 + nameLength + extraLength;
      final aesStrength = _aesStrength(extra.sublist(nameLength));
      if (aesStrength != null) {
        return await _verifyAes(file, dataOffset, aesStrength, password);
      }
      return await _verifyZipCrypto(file, dataOffset, header, flags, password);
    } catch (_) {
      return const ZipPasswordCheckResult(ZipPasswordCheckStatus.unsupported);
    } finally {
      await file.close();
    }
  }

  ZipFileHeader? _firstEncryptedHeader(String zipPath) {
    final stream = InputFileStream(zipPath);
    try {
      final directory = ZipDirectory()..read(stream);
      for (final header in directory.fileHeaders) {
        if (!header.filename.endsWith('/') &&
            !header.filename.startsWith('.') &&
            header.generalPurposeBitFlag & 0x1 != 0) {
          return header;
        }
      }
      return null;
    } finally {
      stream.close();
    }
  }

  Future<ZipPasswordCheckResult> _verifyAes(
    RandomAccessFile file,
    int offset,
    int strength,
    String password,
  ) async {
    final saltLength = switch (strength) {
      1 => 8,
      2 => 12,
      3 => 16,
      _ => 0,
    };
    if (saltLength == 0) {
      return const ZipPasswordCheckResult(ZipPasswordCheckStatus.unsupported);
    }
    await file.setPosition(offset);
    final bytes = await file.read(saltLength + 2);
    if (bytes.length != saltLength + 2) {
      return const ZipPasswordCheckResult(ZipPasswordCheckStatus.unsupported);
    }
    final keySize =
        strength == 1
            ? 16
            : strength == 2
            ? 24
            : 32;
    final derived = _pbkdf2Sha1(
      password.codeUnits,
      bytes.sublist(0, saltLength),
      keySize * 2 + 2,
    );
    final matches =
        derived[keySize * 2] == bytes[saltLength] &&
        derived[keySize * 2 + 1] == bytes[saltLength + 1];
    return ZipPasswordCheckResult(
      matches
          ? ZipPasswordCheckStatus.accepted
          : ZipPasswordCheckStatus.rejected,
    );
  }

  Future<ZipPasswordCheckResult> _verifyZipCrypto(
    RandomAccessFile file,
    int offset,
    ZipFileHeader header,
    int flags,
    String password,
  ) async {
    await file.setPosition(offset);
    final encryptedHeader = await file.read(12);
    if (encryptedHeader.length != 12) {
      return const ZipPasswordCheckResult(ZipPasswordCheckStatus.unsupported);
    }
    var key0 = 0x12345678;
    var key1 = 0x23456789;
    var key2 = 0x34567890;
    void update(int value) {
      key0 = _crc32Byte(key0, value);
      key1 = (key1 + (key0 & 0xff)) * 134775813 + 1;
      key1 &= 0xffffffff;
      key2 = _crc32Byte(key2, key1 >>> 24);
    }

    for (final value in password.codeUnits) {
      update(value);
    }
    var last = 0;
    for (final value in encryptedHeader) {
      final temp = (key2 & 0xffff) | 2;
      last = value ^ (((temp * (temp ^ 1)) >>> 8) & 0xff);
      update(last);
    }
    final expected =
        flags & 0x08 != 0
            ? (header.lastModifiedFileTime >>> 8) & 0xff
            : (header.crc32 >>> 24) & 0xff;
    return ZipPasswordCheckResult(
      last == expected
          ? ZipPasswordCheckStatus.accepted
          : ZipPasswordCheckStatus.rejected,
    );
  }

  Uint8List _pbkdf2Sha1(List<int> password, List<int> salt, int length) {
    final output = <int>[];
    for (var index = 1; output.length < length; index++) {
      final block = <int>[...salt, 0, 0, 0, index];
      var value = Hmac(sha1, password).convert(block).bytes;
      final result = List<int>.from(value);
      for (var round = 1; round < 1000; round++) {
        value = Hmac(sha1, password).convert(value).bytes;
        for (var i = 0; i < result.length; i++) {
          result[i] ^= value[i];
        }
      }
      output.addAll(result);
    }
    return Uint8List.fromList(output.sublist(0, length));
  }

  int? _aesStrength(List<int> extra) {
    for (var index = 0; index + 4 <= extra.length;) {
      final id = _u16(extra, index);
      final length = _u16(extra, index + 2);
      if (index + 4 + length > extra.length) return null;
      if (id == _aesExtraFieldId && length >= 7) return extra[index + 8];
      index += 4 + length;
    }
    return null;
  }

  int _u16(List<int> bytes, int offset) =>
      bytes[offset] | bytes[offset + 1] << 8;
  int _u32(List<int> bytes, int offset) =>
      _u16(bytes, offset) | _u16(bytes, offset + 2) << 16;

  int _crc32Byte(int crc, int value) {
    var result = (crc ^ value) & 0xffffffff;
    for (var i = 0; i < 8; i++) {
      result = result & 1 == 0 ? result >>> 1 : (result >>> 1) ^ 0xedb88320;
    }
    return result & 0xffffffff;
  }
}
