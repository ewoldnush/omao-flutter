import 'package:freezed_annotation/freezed_annotation.dart';

import 'audio_entry.dart';

part 'playlist.freezed.dart';

enum RepeatMode {
  sequential,//列表顺序播放
  single,//单曲循环
  shuffle,//随机播放
  listOne, // 列表播放一次（整份列表按顺序播完最后一首后暂停）
}

@freezed
class PlaylistItem with _$PlaylistItem {
  const factory PlaylistItem({
    required String uid,
    required AudioEntry entry,
  }) = _PlaylistItem;
}

@freezed
class Playlist with _$Playlist {
  const factory Playlist({
    @Default([]) List<PlaylistItem> items,
    @Default(-1) int currentIndex,
    @Default(RepeatMode.sequential) RepeatMode repeatMode,
  }) = _Playlist;

  const Playlist._();

  PlaylistItem? get currentItem =>
      currentIndex >= 0 && currentIndex < items.length
          ? items[currentIndex]
          : null;

  bool get isEmpty => items.isEmpty;
  bool get isNotEmpty => items.isNotEmpty;
  int get length => items.length;
}
