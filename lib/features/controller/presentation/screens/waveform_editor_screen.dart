// import 'dart:math';
//
// import 'package:flutter/material.dart';
// import 'package:flutter_riverpod/flutter_riverpod.dart';
//
// import '../../../../core/theme/app_colors.dart';
// import '../../../../core/theme/app_icons.dart';
// import '../../../../shared/widgets/omao_back_button.dart';
// import '../../../../shared/widgets/omao_toast.dart';
// import '../../application/providers/controller_providers.dart';
// import '../../domain/models/waveform.dart';
//
// class WaveformEditorScreen extends ConsumerStatefulWidget {
//   final Waveform? existingWaveform;
//   final WaveformChannel channel;
//
//   const WaveformEditorScreen({
//     super.key,
//     this.existingWaveform,
//     required this.channel,
//   });
//
//   @override
//   ConsumerState<WaveformEditorScreen> createState() =>
//       _WaveformEditorScreenState();
// }
//
// class _WaveformEditorScreenState extends ConsumerState<WaveformEditorScreen>
//     with SingleTickerProviderStateMixin {
//   late TabController _tabController;
//   late TextEditingController _nameController;
//
//   static const _maxPages = 4;
//   static const _pageMs = 8000;
//   static const _stepMs = 1000;
//   static const _minValue = 15;
//
//   int _enabledPages = 1;
//   late List<List<_KeyframePoint>> _pages;
//
//   @override
//   void initState() {
//     super.initState();
//     _tabController = TabController(length: _maxPages, vsync: this);
//
//     final waveform = widget.existingWaveform;
//     _nameController = TextEditingController(text: waveform?.name ?? '');
//
//     if (waveform != null) {
//       _enabledPages = max(1, (waveform.durationMs / _pageMs).ceil());
//       _pages = _buildPages(waveform.keyframes);
//     } else {
//       _pages = List.generate(_maxPages, (_) => _defaultPage());
//     }
//   }
//
//   @override
//   void dispose() {
//     _tabController.dispose();
//     _nameController.dispose();
//     super.dispose();
//   }
//
//   List<List<_KeyframePoint>> _buildPages(List<WaveformKeyframe> keyframes) {
//     final pages = List.generate(_maxPages, (_) => <_KeyframePoint>[]);
//
//     for (final kf in keyframes) {
//       final pageIndex = kf.timeMs ~/ _pageMs;
//       final localMs = kf.timeMs % _pageMs;
//       if (pageIndex < _maxPages) {
//         pages[pageIndex].add(_KeyframePoint(timeMs: localMs, value: kf.value));
//       }
//     }
//
//     for (var i = 0; i < _maxPages; i++) {
//       if (pages[i].isEmpty) {
//         pages[i] = _defaultPage();
//       }
//       pages[i].sort((a, b) => a.timeMs.compareTo(b.timeMs));
//     }
//
//     return pages;
//   }
//
//   List<_KeyframePoint> _defaultPage() {
//     return List.generate(
//       (_pageMs / _stepMs).ceil() + 1,
//       (i) => _KeyframePoint(timeMs: i * _stepMs, value: _minValue),
//     );
//   }
//
//   String get _channelLabel =>
//       widget.channel == WaveformChannel.swing ? '摇摆' : '震动';
//
//   @override
//   Widget build(BuildContext context) {
//     return Scaffold(
//       appBar: AppBar(
//         automaticallyImplyLeading: false,
//         leadingWidth: 56,
//         leading: const Padding(
//           padding: EdgeInsets.only(left: 16),
//           child: Center(child: OmaoBackButton()),
//         ),
//         title: Text(
//           widget.existingWaveform != null
//               ? '编辑$_channelLabel波形'
//               : '新建$_channelLabel波形',
//         ),
//         actions: [TextButton(onPressed: _save, child: const Text('保存'))],
//       ),
//       body: Column(
//         children: [
//           Padding(
//             padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
//             child: TextField(
//               controller: _nameController,
//               maxLength: 10,
//               decoration: const InputDecoration(
//                 labelText: '波形名称',
//                 hintText: '最多5个汉字',
//                 border: OutlineInputBorder(),
//                 counterText: '',
//               ),
//             ),
//           ),
//           _buildPageTabs(),
//           Expanded(child: _buildEditor()),
//           _buildBottomActions(),
//         ],
//       ),
//     );
//   }
//
//   Widget _buildPageTabs() {
//     return Row(
//       children: [
//         Expanded(
//           child: TabBar(
//             controller: _tabController,
//             tabs: List.generate(_maxPages, (i) {
//               final enabled = i < _enabledPages;
//               return Tab(
//                 child: Text(
//                   '${i + 1}',
//                   style: TextStyle(color: enabled ? null : AppColors.textHint),
//                 ),
//               );
//             }),
//           ),
//         ),
//         IconButton(
//           icon: const Icon(Icons.add_circle_outline),
//           onPressed:
//               _enabledPages < _maxPages
//                   ? () => setState(() {
//                     _enabledPages++;
//                   })
//                   : null,
//         ),
//         IconButton(
//           icon: const Icon(Icons.remove_circle_outline),
//           onPressed:
//               _enabledPages > 1
//                   ? () => setState(() {
//                     _enabledPages--;
//                     if (_tabController.index >= _enabledPages) {
//                       _tabController.animateTo(_enabledPages - 1);
//                     }
//                   })
//                   : null,
//         ),
//       ],
//     );
//   }
//
//   Widget _buildEditor() {
//     return TabBarView(
//       controller: _tabController,
//       children: List.generate(_maxPages, (pageIndex) {
//         if (pageIndex >= _enabledPages) {
//           return const Center(
//             child: Text('此页面未启用', style: TextStyle(color: AppColors.textHint)),
//           );
//         }
//         return Padding(
//           padding: const EdgeInsets.all(16),
//           child: _WaveformChart(
//             points: _pages[pageIndex],
//             color:
//                 widget.channel == WaveformChannel.swing
//                     ? AppColors.primary
//                     : AppColors.secondary,
//             onUpdate:
//                 (points) => setState(() {
//                   _pages[pageIndex] = points;
//                 }),
//           ),
//         );
//       }),
//     );
//   }
//
//   Widget _buildBottomActions() {
//     return Padding(
//       padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
//       child: Row(
//         mainAxisAlignment: MainAxisAlignment.spaceEvenly,
//         children: [
//           OutlinedButton.icon(
//             onPressed: _resetCurrentPage,
//             icon: const Icon(Icons.refresh),
//             label: const Text('重置本页'),
//           ),
//           if (widget.existingWaveform != null)
//             OutlinedButton.icon(
//               onPressed: _delete,
//               icon: AppIcons.icon(
//                 AppIcons.delete,
//                 size: 20,
//                 color: AppColors.error,
//               ),
//               label: const Text('删除', style: TextStyle(color: AppColors.error)),
//             ),
//         ],
//       ),
//     );
//   }
//
//   void _resetCurrentPage() {
//     setState(() {
//       _pages[_tabController.index] = _defaultPage();
//     });
//   }
//
//   Future<void> _save() async {
//     final name = _nameController.text.trim();
//     if (name.isEmpty) {
//       OmaoToast.show(context, '请输入波形名称', isSuccess: false);
//       return;
//     }
//
//     final keyframes = <WaveformKeyframe>[];
//     for (var page = 0; page < _enabledPages; page++) {
//       final baseMs = page * _pageMs;
//       final points = _pages[page];
//
//       for (final p in points) {
//         keyframes.add(
//           WaveformKeyframe(timeMs: baseMs + p.timeMs, value: p.value),
//         );
//       }
//     }
//
//     final waveform = Waveform(
//       id: widget.existingWaveform?.id ?? 0,
//       name: name,
//       channel: widget.channel,
//       durationMs: _enabledPages * _pageMs,
//       isBuiltIn: false,
//       keyframes: keyframes,
//     );
//
//     final repo = ref.read(controllerRepositoryProvider);
//     await repo.saveWaveform(waveform);
//     ref.invalidate(waveformsProvider);
//
//     if (mounted) Navigator.of(context).pop();
//   }
//
//   Future<void> _delete() async {
//     final confirmed = await showDialog<bool>(
//       context: context,
//       builder:
//           (ctx) => AlertDialog(
//             title: const Text('删除波形'),
//             content: const Text('确定要删除这个波形吗？'),
//             actions: [
//               TextButton(
//                 onPressed: () => Navigator.of(ctx).pop(false),
//                 child: const Text('取消'),
//               ),
//               TextButton(
//                 onPressed: () => Navigator.of(ctx).pop(true),
//                 child: const Text(
//                   '删除',
//                   style: TextStyle(color: AppColors.error),
//                 ),
//               ),
//             ],
//           ),
//     );
//
//     if (confirmed == true && widget.existingWaveform != null) {
//       final repo = ref.read(controllerRepositoryProvider);
//       await repo.deleteWaveform(widget.existingWaveform!.id);
//       ref.invalidate(waveformsProvider);
//       if (mounted) Navigator.of(context).pop();
//     }
//   }
// }
//
// class _KeyframePoint {
//   final int timeMs;
//   int value;
//
//   _KeyframePoint({required this.timeMs, required this.value});
// }
//
// class _WaveformChart extends StatefulWidget {
//   final List<_KeyframePoint> points;
//   final Color color;
//   final ValueChanged<List<_KeyframePoint>> onUpdate;
//
//   const _WaveformChart({
//     required this.points,
//     required this.color,
//     required this.onUpdate,
//   });
//
//   @override
//   State<_WaveformChart> createState() => _WaveformChartState();
// }
//
// class _WaveformChartState extends State<_WaveformChart> {
//   static const _minValue = 15;
//   static const _maxValue = 100;
//   static const _pageMs = 8000;
//
//   int? _activePointIndex;
//
//   @override
//   Widget build(BuildContext context) {
//     return LayoutBuilder(
//       builder: (context, constraints) {
//         return GestureDetector(
//           onPanStart: (details) => _onDragStart(details, constraints),
//           onPanUpdate: (details) => _onDragUpdate(details, constraints),
//           onPanEnd: (_) => _activePointIndex = null,
//           child: CustomPaint(
//             size: Size(constraints.maxWidth, constraints.maxHeight),
//             painter: _WaveformPainter(
//               points: widget.points,
//               color: widget.color,
//               activeIndex: _activePointIndex,
//             ),
//           ),
//         );
//       },
//     );
//   }
//
//   void _onDragStart(DragStartDetails details, BoxConstraints constraints) {
//     final x = details.localPosition.dx;
//     final y = details.localPosition.dy;
//
//     double minDist = double.infinity;
//     int? closest;
//
//     for (var i = 0; i < widget.points.length; i++) {
//       final px = widget.points[i].timeMs / _pageMs * constraints.maxWidth;
//       final py =
//           (1 - (widget.points[i].value - _minValue) / (_maxValue - _minValue)) *
//           constraints.maxHeight;
//       final dist = sqrt(pow(x - px, 2) + pow(y - py, 2));
//       if (dist < minDist && dist < 30) {
//         minDist = dist;
//         closest = i;
//       }
//     }
//
//     _activePointIndex = closest;
//     if (closest != null) {
//       _updateValue(details.localPosition.dy, constraints);
//     }
//   }
//
//   void _onDragUpdate(DragUpdateDetails details, BoxConstraints constraints) {
//     if (_activePointIndex != null) {
//       _updateValue(details.localPosition.dy, constraints);
//     }
//   }
//
//   void _updateValue(double dy, BoxConstraints constraints) {
//     if (_activePointIndex == null) return;
//     final normalized = 1 - (dy / constraints.maxHeight).clamp(0, 1);
//     final value = (_minValue + normalized * (_maxValue - _minValue))
//         .round()
//         .clamp(_minValue, _maxValue);
//     setState(() {
//       widget.points[_activePointIndex!].value = value;
//     });
//     widget.onUpdate(widget.points);
//   }
// }
//
// class _WaveformPainter extends CustomPainter {
//   final List<_KeyframePoint> points;
//   final Color color;
//   final int? activeIndex;
//
//   static const _minValue = 15;
//   static const _maxValue = 100;
//   static const _pageMs = 8000;
//
//   _WaveformPainter({
//     required this.points,
//     required this.color,
//     this.activeIndex,
//   });
//
//   @override
//   void paint(Canvas canvas, Size size) {
//     final linePaint =
//         Paint()
//           ..color = color
//           ..strokeWidth = 2
//           ..style = PaintingStyle.stroke;
//
//     final fillPaint =
//         Paint()
//           ..color = color.withValues(alpha: 0.1)
//           ..style = PaintingStyle.fill;
//
//     final pointPaint =
//         Paint()
//           ..color = color
//           ..style = PaintingStyle.fill;
//
//     final activePointPaint =
//         Paint()
//           ..color = color
//           ..style = PaintingStyle.fill;
//
//     if (points.isEmpty) return;
//
//     final path = Path();
//     final fillPath = Path();
//
//     for (var i = 0; i < points.length; i++) {
//       final x = points[i].timeMs / _pageMs * size.width;
//       final y =
//           (1 - (points[i].value - _minValue) / (_maxValue - _minValue)) *
//           size.height;
//
//       if (i == 0) {
//         path.moveTo(x, y);
//         fillPath.moveTo(x, size.height);
//         fillPath.lineTo(x, y);
//       } else {
//         path.lineTo(x, y);
//         fillPath.lineTo(x, y);
//       }
//     }
//
//     fillPath.lineTo(points.last.timeMs / _pageMs * size.width, size.height);
//     fillPath.close();
//
//     canvas.drawPath(fillPath, fillPaint);
//     canvas.drawPath(path, linePaint);
//
//     for (var i = 0; i < points.length; i++) {
//       final x = points[i].timeMs / _pageMs * size.width;
//       final y =
//           (1 - (points[i].value - _minValue) / (_maxValue - _minValue)) *
//           size.height;
//
//       canvas.drawCircle(
//         Offset(x, y),
//         i == activeIndex ? 8 : 5,
//         i == activeIndex ? activePointPaint : pointPaint,
//       );
//     }
//
//     final gridPaint =
//         Paint()
//           ..color = Colors.grey.withValues(alpha: 0.2)
//           ..strokeWidth = 0.5;
//
//     for (var i = 0; i <= 8; i++) {
//       final x = i / 8 * size.width;
//       canvas.drawLine(Offset(x, 0), Offset(x, size.height), gridPaint);
//     }
//   }
//
//   @override
//   bool shouldRepaint(covariant _WaveformPainter oldDelegate) => true;
// }
