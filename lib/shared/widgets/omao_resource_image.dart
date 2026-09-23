import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/logging/app_logger.dart';
import '../../core/network/api_client.dart';
import '../../core/network/api_endpoints.dart';

/// 展示资源配置接口返回的图片。
///
/// 后台上传图片后 [resourceValue] 通常是文件名（如 `20260502170710_xxx.png`），
/// 需要通过 `/common/download?fileName=` 带鉴权下载，不能直接 Image.network。
class OmaoResourceImage extends ConsumerStatefulWidget {
  const OmaoResourceImage({
    super.key,
    required this.source,
    this.width,
    this.height,
    this.fit = BoxFit.contain,
    this.placeholder,
    this.fallbackAsset,
    this.logTag,
  });

  final String? source;
  final double? width;
  final double? height;
  final BoxFit fit;
  final Widget? placeholder;
  final String? fallbackAsset;
  final String? logTag;

  @override
  ConsumerState<OmaoResourceImage> createState() => _OmaoResourceImageState();
}

class _OmaoResourceImageState extends ConsumerState<OmaoResourceImage> {
  Uint8List? _bytes;
  bool _loading = true;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant OmaoResourceImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.source != widget.source) {
      _load();
    }
  }

  Future<void> _load() async {
    final raw = widget.source?.trim();
    if (!mounted) return;

    if (raw == null || raw.isEmpty) {
      setState(() {
        _bytes = null;
        _loading = false;
        _failed = true;
      });
      return;
    }

    setState(() {
      _loading = true;
      _failed = false;
      _bytes = null;
    });

    final memoryBytes = _decodeBase64Image(raw);
    if (memoryBytes != null) {
      AppLogger().info(
        '[ResourceImage] ${widget.logTag ?? ''} render=base64 '
        'bytes=${memoryBytes.length}',
      );
      if (!mounted) return;
      setState(() {
        _bytes = memoryBytes;
        _loading = false;
      });
      return;
    }

    final candidates = _buildDownloadCandidates(raw);
    AppLogger().info(
      '[ResourceImage] ${widget.logTag ?? ''} candidates=$candidates',
    );

    for (final candidate in candidates) {
      final bytes = await _downloadBytes(candidate);
      if (bytes != null && _looksLikeImageBytes(bytes)) {
        AppLogger().info(
          '[ResourceImage] ${widget.logTag ?? ''} render=download '
          'url=$candidate bytes=${bytes.length}',
        );
        if (!mounted) return;
        setState(() {
          _bytes = bytes;
          _loading = false;
        });
        return;
      }
      AppLogger().warning(
        '[ResourceImage] ${widget.logTag ?? ''} invalid_response url=$candidate',
      );
    }

    if (!mounted) return;
    AppLogger().warning(
      '[ResourceImage] ${widget.logTag ?? ''} render=fallback_asset '
      'asset=${widget.fallbackAsset}',
    );
    setState(() {
      _loading = false;
      _failed = true;
    });
  }

  Future<Uint8List?> _downloadBytes(String url) async {
    try {
      final dio = ref.read(dioProvider);
      final response = await dio.get<List<int>>(
        url,
        options: Options(
          responseType: ResponseType.bytes,
          followRedirects: true,
          validateStatus: (status) => status != null && status < 500,
        ),
      );
      final data = response.data;
      if (data == null || data.isEmpty) return null;
      return Uint8List.fromList(data);
    } catch (error, stackTrace) {
      AppLogger().error(
        '[ResourceImage] ${widget.logTag ?? ''} download_failed url=$url '
        'error=$error',
        error: error,
        stackTrace: stackTrace,
      );
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return _buildLoading();
    }

    final bytes = _bytes;
    if (bytes != null) {
      return Image.memory(
        bytes,
        width: widget.width,
        height: widget.height,
        fit: widget.fit,
        filterQuality: FilterQuality.high,
        gaplessPlayback: true,
        errorBuilder: (_, __, ___) => _buildFallback(),
      );
    }

    if (_failed) {
      return _buildFallback();
    }

    return _buildLoading();
  }

  Widget _buildLoading() {
    return SizedBox(
      width: widget.width,
      height: widget.height,
      child: const Center(
        child: SizedBox(
          width: 24,
          height: 24,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      ),
    );
  }

  Widget _buildFallback() {
    final asset = widget.fallbackAsset?.trim();
    if (asset != null && asset.isNotEmpty) {
      return Image.asset(
        asset,
        width: widget.width,
        height: widget.height,
        fit: widget.fit,
        filterQuality: FilterQuality.high,
        gaplessPlayback: true,
        errorBuilder: (_, __, ___) => _buildPlaceholder(),
      );
    }
    return _buildPlaceholder();
  }

  Widget _buildPlaceholder() {
    return SizedBox(
      width: widget.width,
      height: widget.height,
      child:
          widget.placeholder ??
          Icon(
            Icons.qr_code,
            size: (widget.width ?? 120) * 0.75,
            color: Colors.black.withValues(alpha: 0.35),
          ),
    );
  }
}

List<String> _buildDownloadCandidates(String raw) {
  final value = raw.trim();
  if (value.isEmpty) return const [];

  if (value.startsWith('http://') || value.startsWith('https://')) {
    return [value];
  }
  if (value.startsWith('//')) {
    return ['https:$value'];
  }

  final encoded = Uri.encodeQueryComponent(value);
  final base = ApiEndpoints.baseUrl;
  final candidates = <String>[
    '$base/common/download?fileName=$encoded',
    '$base/common/download/resource?resource=$encoded',
    '$base/$value',
  ];

  if (value.startsWith('/')) {
    candidates.insert(0, Uri.parse(base).resolve(value).toString());
  }

  return candidates.toSet().toList();
}

Uint8List? _decodeBase64Image(String raw) {
  if (raw.startsWith('data:image')) {
    final commaIndex = raw.indexOf(',');
    if (commaIndex == -1) return null;
    try {
      return base64Decode(raw.substring(commaIndex + 1));
    } catch (_) {
      return null;
    }
  }

  final compact = raw.replaceAll(RegExp(r'\s'), '');
  if (compact.length < 64) return null;
  if (!RegExp(r'^[A-Za-z0-9+/=]+$').hasMatch(compact)) return null;

  try {
    final bytes = base64Decode(compact);
    return _looksLikeImageBytes(bytes) ? bytes : null;
  } catch (_) {
    return null;
  }
}

bool _looksLikeImageBytes(Uint8List bytes) {
  if (bytes.length < 4) return false;

  final isPng =
      bytes[0] == 0x89 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x4E &&
      bytes[3] == 0x47;
  final isJpeg = bytes[0] == 0xFF && bytes[1] == 0xD8;
  final isGif =
      bytes[0] == 0x47 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46 &&
      bytes[3] == 0x38;
  final isWebp =
      bytes.length >= 12 &&
      bytes[0] == 0x52 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46 &&
      bytes[3] == 0x46 &&
      bytes[8] == 0x57 &&
      bytes[9] == 0x45 &&
      bytes[10] == 0x42 &&
      bytes[11] == 0x50;

  if (isPng || isJpeg || isGif || isWebp) {
    return true;
  }

  // 避免把 JSON 错误页当成图片（如 {"code":401,...}）
  if (bytes[0] == 0x7B || bytes[0] == 0x3C) {
    return false;
  }

  return false;
}
