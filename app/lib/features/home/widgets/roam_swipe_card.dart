import 'package:flutter/material.dart';
import 'package:super_collection/core/ui/app_haptics.dart';

enum RoamSwipeDir { left, right }

/// 漫游叠卡前卡：左右滑均可飞出换下一张。
class RoamSwipeCard extends StatefulWidget {
  const RoamSwipeCard({
    super.key,
    required this.child,
    required this.onDismissed,
    this.onProgress,
    this.onTap,
  });

  final Widget child;
  final ValueChanged<RoamSwipeDir> onDismissed;
  final ValueChanged<double>? onProgress;
  final VoidCallback? onTap;

  @override
  State<RoamSwipeCard> createState() => RoamSwipeCardState();
}

class RoamSwipeCardState extends State<RoamSwipeCard>
    with SingleTickerProviderStateMixin {
  Offset _offset = Offset.zero;
  late final AnimationController _anim;
  Offset _from = Offset.zero;
  Offset _to = Offset.zero;
  bool _settling = false;

  @override
  void initState() {
    super.initState();
    _anim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
    )..addListener(_onAnim);
  }

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  double get _angle => (_offset.dx / 420) * 0.28;

  double _progressFor(Offset offset) {
    final w = MediaQuery.sizeOf(context).width;
    return (offset.dx.abs() / (w * 0.42)).clamp(0.0, 1.0);
  }

  void _emit() => widget.onProgress?.call(_progressFor(_offset));

  void _onAnim() {
    setState(() {
      _offset = Offset.lerp(_from, _to, _anim.value)!;
    });
    _emit();
  }

  void _snapBack() {
    _to = Offset.zero;
    _anim.duration = const Duration(milliseconds: 200);
    _anim.forward(from: 0).whenComplete(() {
      if (!mounted) return;
      _settling = false;
      _emit();
    });
  }

  void _onHorizontalDragUpdate(DragUpdateDetails d) {
    if (_settling) return;
    setState(() => _offset += Offset(d.delta.dx, 0));
    _emit();
  }

  void _onHorizontalDragEnd(DragEndDetails d) {
    if (_settling) return;
    final w = MediaQuery.sizeOf(context).width;
    final vx = d.velocity.pixelsPerSecond.dx;
    final signed = _offset.dx == 0 ? vx : _offset.dx;
    final goingLeft = signed < 0;
    final pass = _offset.dx.abs() > w * 0.22 || vx.abs() > 900;
    _settling = true;
    _from = _offset;
    if (!pass) {
      _snapBack();
      return;
    }
    AppHaptics.tap();
    final dir = goingLeft ? -1.0 : 1.0;
    _to = Offset(dir * (w + 80), _offset.dy * 0.4);
    _anim.duration = const Duration(milliseconds: 220);
    _anim.forward(from: 0).whenComplete(() {
      if (!mounted) return;
      _settling = false;
      _offset = Offset.zero;
      widget.onDismissed(
        goingLeft ? RoamSwipeDir.left : RoamSwipeDir.right,
      );
    });
  }

  /// 「不再回顾」等：飞出后由外层换卡。
  Future<void> dismissAway() async {
    if (_settling) return;
    _settling = true;
    AppHaptics.tap();
    final w = MediaQuery.sizeOf(context).width;
    _from = _offset;
    _to = Offset(w + 80, -48);
    _anim.duration = const Duration(milliseconds: 280);
    await _anim.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: _offset.distance < 8 && !_settling
          ? () {
              AppHaptics.select();
              widget.onTap?.call();
            }
          : null,
      onHorizontalDragUpdate: _onHorizontalDragUpdate,
      onHorizontalDragEnd: _onHorizontalDragEnd,
      child: Transform.translate(
        offset: _offset,
        child: Transform.rotate(
          angle: _angle,
          child: widget.child,
        ),
      ),
    );
  }
}
