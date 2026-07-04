import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../../core/protocol.dart';
import '../remote_engine.dart';

/// Full remote-desktop view: the host's hardware-encoded video track with a
/// trackpad-style input layer on top.
///
/// Input model (phones are small, screens are big):
///  - one-finger drag moves a *virtual cursor* (relative, trackpad feel)
///  - tap = left click at the cursor; long-press = right click
///  - two-finger drag = scroll
///  - keyboard button raises the soft keyboard; modifier bar for shortcuts
/// Pointer-moves ride the unreliable `input` channel and never block video.
class ScreenViewer extends StatefulWidget {
  const ScreenViewer({super.key, required this.engine});

  final RemoteEngine engine;

  @override
  State<ScreenViewer> createState() => _ScreenViewerState();
}

class _ScreenViewerState extends State<ScreenViewer> {
  RemoteEngine get engine => widget.engine;

  /// Virtual cursor in normalized [0,1] video coordinates.
  double _cx = 0.5, _cy = 0.5;

  /// Trackpad gain: finger movement -> cursor movement multiplier.
  static const _gain = 1.4;

  final _keyboardFocus = FocusNode();
  final _textController = TextEditingController();
  bool _keyboardVisible = false;
  final _activeModifiers = <String>{};

  @override
  void initState() {
    super.initState();
    engine.addListener(_refresh);
  }

  void _refresh() => setState(() {});

  @override
  void dispose() {
    engine.removeListener(_refresh);
    _keyboardFocus.dispose();
    _textController.dispose();
    super.dispose();
  }

  void _moveCursor(Offset delta, Size viewSize) {
    setState(() {
      _cx = (_cx + delta.dx * _gain / viewSize.width).clamp(0.0, 1.0);
      _cy = (_cy + delta.dy * _gain / viewSize.height).clamp(0.0, 1.0);
    });
    engine.sendInput(InputMsg.pointerMove(_cx, _cy));
  }

  void _sendKey(String key) {
    engine.sendInput(
        InputMsg.key(key, modifiers: _activeModifiers.toList(), down: true));
    engine.sendInput(
        InputMsg.key(key, modifiers: _activeModifiers.toList(), down: false));
    setState(() => _activeModifiers.clear());
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black54,
        title: Text(
          (engine.hostInfo?['name'] as String?) ?? 'Remote desktop',
          style: const TextStyle(fontSize: 16),
        ),
        actions: [
          PopupMenuButton<String>(
            icon: const Icon(Icons.tune),
            onSelected: engine.setQuality,
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'auto', child: Text('Auto quality')),
              PopupMenuItem(value: 'sharp', child: Text('Prioritize sharpness')),
              PopupMenuItem(value: 'smooth', child: Text('Prioritize smoothness')),
            ],
          ),
          IconButton(
            icon: const Icon(Icons.keyboard),
            onPressed: () => setState(() => _keyboardVisible = !_keyboardVisible),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: LayoutBuilder(builder: (context, constraints) {
              final viewSize =
                  Size(constraints.maxWidth, constraints.maxHeight);
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                // Scale gesture subsumes pan and reports finger count:
                // 1 finger = trackpad cursor, 2 fingers = scroll.
                onScaleUpdate: (d) {
                  if (d.pointerCount >= 2) {
                    engine.sendInput(InputMsg.scroll(
                        -d.focalPointDelta.dx / 12, -d.focalPointDelta.dy / 12));
                  } else {
                    _moveCursor(d.focalPointDelta, viewSize);
                  }
                },
                onTap: () => engine.sendInput(InputMsg.tap(_cx, _cy)),
                onDoubleTap: () {
                  engine.sendInput(InputMsg.tap(_cx, _cy));
                  engine.sendInput(InputMsg.tap(_cx, _cy));
                },
                onLongPress: () =>
                    engine.sendInput(InputMsg.tap(_cx, _cy, button: 2)),
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: engine.hasVideo
                          ? RTCVideoView(
                              engine.renderer,
                              objectFit: RTCVideoViewObjectFit
                                  .RTCVideoViewObjectFitContain,
                            )
                          : const Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  CircularProgressIndicator(),
                                  SizedBox(height: 12),
                                  Text('Waiting for the host screen…',
                                      style: TextStyle(color: Colors.white70)),
                                ],
                              ),
                            ),
                    ),
                    // Virtual cursor.
                    Positioned(
                      left: _cx * viewSize.width - 12,
                      top: _cy * viewSize.height - 12,
                      child: IgnorePointer(
                        child: Container(
                          width: 24,
                          height: 24,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white, width: 2),
                            color: Colors.white24,
                            boxShadow: const [
                              BoxShadow(color: Colors.black45, blurRadius: 6)
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            }),
          ),
          if (_keyboardVisible) _buildKeyboardBar(),
        ],
      ),
    );
  }

  Widget _buildKeyboardBar() {
    Widget mod(String name, String label) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: FilterChip(
            label: Text(label),
            selected: _activeModifiers.contains(name),
            visualDensity: VisualDensity.compact,
            onSelected: (on) => setState(() {
              on ? _activeModifiers.add(name) : _activeModifiers.remove(name);
            }),
          ),
        );

    Widget key(String name, IconData icon) => IconButton(
          icon: Icon(icon, size: 18),
          visualDensity: VisualDensity.compact,
          onPressed: () => _sendKey(name),
        );

    return SafeArea(
      top: false,
      child: Container(
        color: Colors.grey.shade900,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  mod('ctrl', 'ctrl'),
                  mod('alt', 'alt'),
                  mod('shift', 'shift'),
                  mod('meta', 'cmd'),
                  const SizedBox(width: 8),
                  key(PortableKey.escape, Icons.close),
                  key(PortableKey.tab, Icons.keyboard_tab),
                  key(PortableKey.up, Icons.arrow_drop_up),
                  key(PortableKey.down, Icons.arrow_drop_down),
                  key(PortableKey.left, Icons.arrow_left),
                  key(PortableKey.right, Icons.arrow_right),
                  key(PortableKey.enter, Icons.keyboard_return),
                ],
              ),
            ),
            TextField(
              controller: _textController,
              focusNode: _keyboardFocus,
              autofocus: true,
              style: const TextStyle(color: Colors.white),
              decoration: const InputDecoration(
                hintText: 'Type here — sent to the host',
                hintStyle: TextStyle(color: Colors.white38),
                isDense: true,
              ),
              onChanged: (v) {
                if (v.isNotEmpty) {
                  engine.sendInput(InputMsg.text(v));
                  _textController.clear();
                }
              },
              onSubmitted: (_) {
                _sendKey(PortableKey.enter);
                _keyboardFocus.requestFocus();
              },
            ),
          ],
        ),
      ),
    );
  }
}
