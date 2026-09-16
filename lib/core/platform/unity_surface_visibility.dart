import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Whether the native Unity activity currently covers the Flutter surface.
///
/// Flutter overlays cannot be seen while Unity is foregrounded. Keep this
/// state separate from story playback: Unity can show its menu without an
/// active story session.
final unitySurfaceVisibleProvider = StateProvider<bool>((ref) => false);
