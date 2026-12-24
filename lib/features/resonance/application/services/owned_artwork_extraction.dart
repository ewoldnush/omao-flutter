import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../../../../core/platform/audio_artwork_bridge.dart';
import 'import_artifact_lifecycle.dart';

/// Native code returns bytes only; the owned artifact performs all file writes.
class OwnedArtworkExtraction {
  OwnedArtworkExtraction(this.bridge);
  final AudioArtworkBridge bridge;

  Future<String?> extract({
    required String inputPath,
    required OwnedImportArtifact artifact,
  }) async {
    final bytes = await artifact.runExternalTask(
      () => bridge.readEmbeddedArtwork(inputPath: inputPath),
    );
    if (bytes == null || bytes.isEmpty) return null;
    final name = 'cover.${_extension(bytes)}';
    const chunkSize = 256 * 1024;
    Stream<List<int>> chunks() async* {
      for (var offset = 0; offset < bytes.length; offset += chunkSize) {
        final end =
            offset + chunkSize < bytes.length
                ? offset + chunkSize
                : bytes.length;
        yield Uint8List.sublistView(bytes, offset, end);
      }
    }

    await artifact.copyFrom(chunks(), name);
    return p.join(artifact.path, name);
  }

  static String _extension(Uint8List bytes) {
    if (bytes.length >= 3 &&
        bytes[0] == 0xff &&
        bytes[1] == 0xd8 &&
        bytes[2] == 0xff) {
      return 'jpg';
    }
    if (bytes.length >= 8 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4e &&
        bytes[3] == 0x47) {
      return 'png';
    }
    if (bytes.length >= 6 &&
        bytes[0] == 0x47 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x38 &&
        (bytes[4] == 0x37 || bytes[4] == 0x39) &&
        bytes[5] == 0x61) {
      return 'gif';
    }
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return 'webp';
    }
    if (bytes.length >= 2 && bytes[0] == 0x42 && bytes[1] == 0x4d) return 'bmp';
    return 'jpg';
  }
}
