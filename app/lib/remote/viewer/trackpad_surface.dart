import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../../ui/tether_style.dart';

/// Relative Mac-style input. Scroll deltas follow the fingers; pinch deltas
/// are multiplicative (1 is unchanged). Supply a bounded area for this widget.
/// Overlay controls are hit-tested separately and must supply their own labels.
class TrackpadSurface extends StatefulWidget {
  const TrackpadSurface({
    super.key,
    required this.onMove,
    required this.onClick,
    required this.onScroll,
    this.onDragStart,
    this.onDragEnd,
    this.onSwipe3,
    this.onPinch,
    this.speed = 1.0,
    this.child,
    this.bare = false,
  }) : assert(speed > 0 && speed < double.infinity);

  final void Function(Offset) onMove;
  final void Function(int button) onClick;
  final void Function(Offset) onScroll;
  final VoidCallback? onDragStart;
  final VoidCallback? onDragEnd;
  final void Function(AxisDirection)? onSwipe3;
  final void Function(double)? onPinch;
  final double speed;
  final Widget? child;

  /// No panel look: an invisible layer over the picture (screen as
  /// trackpad in landscape).
  final bool bare;

  @override
  State<TrackpadSurface> createState() => _TrackpadSurfaceState();
}

enum _Mode { single, undecidedTwo, scroll, pinch, three, blocked }

class _Contact {
  _Contact(this.position, this.time) : origin = position;

  final Offset origin;
  Offset position;
  Duration time;
}

class _TrackpadSurfaceState extends State<TrackpadSurface>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  static const _tapSlop = 8.0;
  static const _tapDuration = Duration(milliseconds: 200);
  static const _halfTapWindow = Duration(milliseconds: 250);
  static const _longPressDuration = Duration(milliseconds: 350);
  static const _velocityExpiry = Duration(milliseconds: 100);
  static const _frameMs = 16.0;

  final _contacts = <int, _Contact>{};
  final _used = ValueNotifier(false);
  final _dragging = ValueNotifier(false);
  Ticker? _tickerOrNull;
  Ticker get _ticker => _tickerOrNull ??= createTicker(_glide);
  Timer? _holdTimer;
  _Mode _mode = _Mode.single;
  int _peakCount = 0;
  bool _tapEligible = false;
  bool _halfTap = false;
  bool _releasing = false;
  bool _cancelled = false;
  bool _swiped = false;
  Duration _started = Duration.zero;
  Duration? _lastTap;
  Offset? _lastTapPosition;
  Offset _anchor = Offset.zero;
  Offset _lastCentroid = Offset.zero;
  double _initialSpan = 0;
  double _lastSpan = 0;
  VelocityTracker? _velocity;
  Duration _lastScrollTime = Duration.zero;
  Offset _releaseVelocity = Offset.zero;
  Offset _glideVelocity = Offset.zero; // Logical px per millisecond.
  Duration _lastFrame = Duration.zero;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  Offset get _centroid =>
      _contacts.values.fold(Offset.zero, (sum, c) => sum + c.position) /
      _contacts.length.toDouble();

  double get _span =>
      (_contacts.values.first.position - _contacts.values.last.position)
          .distance;

  void _click(int button) {
    HapticFeedback.lightImpact();
    widget.onClick(button);
  }

  void _startDrag() {
    if (_dragging.value) return;
    _holdTimer?.cancel();
    _tapEligible = false;
    _lastTap = null;
    _dragging.value = true;
    HapticFeedback.lightImpact();
    widget.onDragStart?.call();
  }

  void _endDrag() {
    if (!_dragging.value) return;
    _dragging.value = false;
    widget.onDragEnd?.call();
  }

  void _down(PointerDownEvent event) {
    _tickerOrNull?.stop();
    _used.value = true;
    if (_contacts.isEmpty) {
      _started = event.timeStamp;
      _peakCount = 0;
      _tapEligible = true;
      _releasing = false;
      _cancelled = false;
      _swiped = false;
      _mode = _Mode.single;
      _halfTap = _lastTap != null &&
          event.timeStamp >= _lastTap! &&
          event.timeStamp - _lastTap! <= _halfTapWindow &&
          (event.localPosition - _lastTapPosition!).distance < 32;
      _lastTap = null;
      _releaseVelocity = Offset.zero;
      _velocity = null;
    }
    _contacts[event.pointer] = _Contact(event.localPosition, event.timeStamp);
    _peakCount = math.max(_peakCount, _contacts.length);
    _holdTimer?.cancel();

    // Adding a finger after a lift, or during a locked drag, cannot silently
    // change the meaning of the remaining contacts.
    if (_releasing ||
        _dragging.value ||
        _mode == _Mode.blocked ||
        _peakCount > 3) {
      _mode = _Mode.blocked;
      _tapEligible = false;
      _endDrag();
      return;
    }
    switch (_contacts.length) {
      case 1:
        _holdTimer = Timer(_longPressDuration, () {
          if (mounted && _contacts.length == 1 && _tapEligible && !_releasing) {
            _startDrag();
          }
        });
        break;
      case 2:
        _halfTap = false;
        _mode = _Mode.undecidedTwo;
        _anchor = _lastCentroid = _centroid;
        _initialSpan = _lastSpan = _span;
        _velocity = VelocityTracker.withKind(event.kind)
          ..addPosition(event.timeStamp, _centroid);
        break;
      case 3:
        _mode = _Mode.three;
        _tapEligible = false;
        _anchor = _centroid;
        break;
    }
  }

  void _move(PointerMoveEvent event) {
    final contact = _contacts[event.pointer];
    if (contact == null || _releasing) return;
    final delta = event.localPosition - contact.position;
    final elapsed = event.timeStamp - contact.time;
    contact.position = event.localPosition;
    contact.time = event.timeStamp;
    if ((contact.position - contact.origin).distance >= _tapSlop) {
      _tapEligible = false;
      _holdTimer?.cancel();
    }

    switch (_mode) {
      case _Mode.single:
        if (_halfTap && !_tapEligible) _startDrag();
        if (delta == Offset.zero) return;
        final ms = elapsed.inMicroseconds > 0
            ? math.max(1.0, elapsed.inMicroseconds / 1000)
            : _frameMs;
        final gain = 1.0 + (delta.distance / ms * 0.9).clamp(0.0, 2.5);
        widget.onMove(delta * gain * widget.speed);
        break;
      case _Mode.undecidedTwo:
      case _Mode.scroll:
      case _Mode.pinch:
        _moveTwo(event.timeStamp);
        break;
      case _Mode.three:
        final travel = _centroid - _anchor;
        if (!_swiped && travel.distance >= 40) {
          _swiped = true;
          final direction = travel.dx.abs() >= travel.dy.abs()
              ? (travel.dx < 0 ? AxisDirection.left : AxisDirection.right)
              : (travel.dy < 0 ? AxisDirection.up : AxisDirection.down);
          widget.onSwipe3?.call(direction);
        }
        break;
      case _Mode.blocked:
        break;
    }
  }

  void _moveTwo(Duration time) {
    final center = _centroid;
    final span = _span;
    final travel = center - _anchor;
    final spread = (span - _initialSpan).abs();
    _velocity?.addPosition(time, center);

    if (_mode == _Mode.undecidedTwo) {
      if (spread > 40 && travel.distance < 24 && _initialSpan > 0) {
        _mode = _Mode.pinch;
      } else if (travel.distance >= _tapSlop &&
          travel.distance * 2 > spread + _tapSlop) {
        _mode = _Mode.scroll;
      } else {
        return;
      }
      _tapEligible = false;
    }
    // Commit to one interpretation until all contacts lift. In particular a
    // pinch must never leak scroll events or fling when its first finger lifts.
    if (_mode == _Mode.pinch) {
      if (_lastSpan > 0 && span > 0 && span != _lastSpan) {
        widget.onPinch?.call(span / _lastSpan);
      }
      _lastSpan = span;
    } else {
      final delta = center - _lastCentroid;
      if (delta != Offset.zero) {
        _lastScrollTime = time;
        widget.onScroll(delta);
      }
      _lastCentroid = center;
    }
  }

  void _up(PointerUpEvent event) => _release(event, cancelled: false);

  void _cancel(PointerCancelEvent event) => _release(event, cancelled: true);

  void _release(PointerEvent event, {required bool cancelled}) {
    final contact = _contacts[event.pointer];
    if (contact == null) return;
    if ((event.localPosition - contact.origin).distance >= _tapSlop) {
      _tapEligible = false;
    }
    _holdTimer?.cancel();
    _cancelled |= cancelled;
    if (!_releasing && _mode == _Mode.scroll && !cancelled) {
      _releaseVelocity =
          _velocity?.getVelocity().pixelsPerSecond ?? Offset.zero;
    }
    _releasing = true;
    final wasDragging = _dragging.value;
    _endDrag();
    _contacts.remove(event.pointer);
    if (_contacts.isNotEmpty) return;

    if (!_cancelled &&
        !wasDragging &&
        _tapEligible &&
        event.timeStamp - _started < _tapDuration) {
      if (_peakCount == 1) {
        _lastTap = event.timeStamp;
        _lastTapPosition = contact.origin;
        _click(0);
      } else if (_peakCount == 2) {
        _click(1);
      }
    } else if (!_cancelled &&
        _mode == _Mode.scroll &&
        event.timeStamp - _lastScrollTime <= _velocityExpiry) {
      _glideVelocity = _releaseVelocity / 1000;
      if (_glideVelocity.distance * _frameMs >= 0.5) {
        _lastFrame = Duration.zero;
        _ticker.start();
      }
    }
  }

  void _glide(Duration elapsed) {
    final ms = (elapsed - _lastFrame).inMicroseconds / 1000;
    _lastFrame = elapsed;
    if (ms <= 0) return;
    // Integrate exponential friction so 60 Hz and 120 Hz travel equally far.
    final decay = math.pow(0.94, ms / _frameMs).toDouble();
    final delta = _glideVelocity * ((1 - decay) / (-math.log(0.94) / _frameMs));
    _glideVelocity *= decay;
    if (_glideVelocity.distance * _frameMs < 0.5) _tickerOrNull?.stop();
    widget.onScroll(delta);
  }

  void _reset() {
    _holdTimer?.cancel();
    _tickerOrNull?.stop();
    _contacts.clear();
    _lastTap = null;
    _endDrag();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _reset();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _reset();
    _tickerOrNull?.dispose();
    _used.dispose();
    _dragging.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Trackpad',
      hint: 'Move with one finger. Tap to click. Use two fingers to scroll or '
          'tap to right click. Pinch to zoom. Hold to drag. '
          'Swipe with three fingers to switch desktops or show Mission Control.',
      onTap: () {
        _used.value = true;
        _click(0);
      },
      onLongPress: () {
        _used.value = true;
        _click(1);
      },
      child: RepaintBoundary(
        child: DecoratedBox(
          decoration: widget.bare
              ? const BoxDecoration()
              : BoxDecoration(
                  color: const Color(0xFF1C1C1E),
                  borderRadius: T.br,
                  border: Border.all(color: T.line, width: 0.5),
                ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
            child: Stack(
              fit: StackFit.expand,
              children: [
                Listener(
                  behavior: HitTestBehavior.opaque,
                  onPointerDown: _down,
                  onPointerMove: _move,
                  onPointerUp: _up,
                  onPointerCancel: _cancel,
                  child: const SizedBox.expand(),
                ),
                Positioned.fill(
                  child: IgnorePointer(
                    child: RepaintBoundary(
                      child: ValueListenableBuilder<bool>(
                        valueListenable: _used,
                        child: Center(
                          child: ExcludeSemantics(
                            child: Text(widget.bare ? '' : 'Trackpad',
                                style: const TextStyle(
                                  color: T.inkFaint,
                                  fontSize: 14,
                                  letterSpacing: 0.3,
                                )),
                          ),
                        ),
                        builder: (context, used, child) => AnimatedOpacity(
                          opacity: used ? 0 : 0.55,
                          duration: const Duration(milliseconds: 220),
                          child: child,
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  top: 10,
                  left: 0,
                  right: 0,
                  child: IgnorePointer(
                    child: RepaintBoundary(
                      child: ValueListenableBuilder<bool>(
                        valueListenable: _dragging,
                        builder: (context, dragging, child) => dragging
                            ? Center(
                                child: Semantics(
                                  label: 'Dragging',
                                  liveRegion: true,
                                  child: ExcludeSemantics(
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                        vertical: 5,
                                      ),
                                      decoration: BoxDecoration(
                                        color: T.surfaceRaised,
                                        borderRadius: BorderRadius.circular(20),
                                        border: Border.all(color: T.line),
                                      ),
                                      child: const Text('Dragging',
                                          style: TextStyle(
                                            color: T.inkDim,
                                            fontSize: 12,
                                          )),
                                    ),
                                  ),
                                ),
                              )
                            : const SizedBox.shrink(),
                      ),
                    ),
                  ),
                ),
                if (widget.child != null) widget.child!,
              ],
            ),
          ),
        ),
      ),
    );
  }
}
