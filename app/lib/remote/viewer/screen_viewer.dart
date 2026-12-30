import 'dart:async';
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kIsWeb, TargetPlatform;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../../core/platform_bits.dart';
import '../../core/protocol.dart';
import '../../ui/liquid_glass.dart';
import '../../ui/web_semantics.dart';
import '../remote_engine.dart';
import 'app_keys.dart';
import 'app_switcher_sheet.dart';
import '../../core/dictation.dart';
import 'viewer_actions_sheet.dart';
import 'fit_size.dart';
import 'mac_keyboard.dart';
import 'trackpad_surface.dart';
import '../../core/orientation_lock.dart';

/// Full remote-desktop view: the host's hardware-encoded video track with a
/// direct-touch input layer on top.
///
/// Input modes (pill at the bottom):
///  - TOUCH (default) — the Mac behaves like a touchscreen. Tap = click right
///    there; one-finger drag = scroll; long-press = right click. No cursor
///    concept at all.
///  - CURSOR — trackpad precision. One-finger glide moves a visible pointer
///    (relative, with gain); tap anywhere clicks AT the pointer;
///    long-press = right click at the pointer.
///  - DRAG — press-move-release (move windows, select text).
/// Always available:
///  - pinch = zoom (a Mac screen on a phone needs it), two-finger drag pans
///    while zoomed, `Nx` chip resets
///  - two quick taps = two clicks = an OS double-click (no gesture delay)
///  - keyboard bar: latching modifiers (⌘⌃⌥⇧) combine with typed keys,
///    so ⌘C is: latch ⌘, type c.
/// Pointer traffic rides the unreliable `input` channel; never blocks video.
class ScreenViewer extends StatefulWidget {
  const ScreenViewer({super.key, required this.engine});

  final RemoteEngine engine;

  /// The previous phone layout: picture only, the phone's own keyboard and
  /// a mode pill instead of the trackpad panel and the Mac keyboard.
  static bool classicLayout = false;

  /// Tests: pretend the device is (or is not) a touch screen.
  static bool? touchOverride;

  @override
  State<ScreenViewer> createState() => _ScreenViewerState();
}

enum _TouchMode { touch, cursor, drag }

class _ScreenViewerState extends State<ScreenViewer> {
  RemoteEngine get engine => widget.engine;

  // --- zoom/pan state -------------------------------------------------------
  double _scale = 1.0;
  Offset _offset = Offset.zero; // translation applied AFTER scaling
  double _startScale = 1.0;
  Offset _startOffset = Offset.zero;
  Offset _startFocal = Offset.zero;
  Size _viewSize = Size.zero;

  /// Size the picture is fitted against (see FitSize): ignores keyboard-style
  /// height-only shrinks so zoom/pan survive the keyboard opening/closing.
  Size _fitSize = Size.zero;

  // --- input state ----------------------------------------------------------
  _TouchMode _mode = _TouchMode.touch;

  /// Apple Pencil / stylus: id of the active stylus pointer. While set, the
  /// finger-gesture stack stands down — the pen IS the pointer (absolute,
  /// press = click at the tip, drag = real drag; the touchscreen contract).
  int? _stylusPointer;
  bool _stylusRightClick = false; // barrel button held at contact

  // 3+ finger system-nav gesture accumulator (Spaces / Mission Control).
  Offset _navAccum = Offset.zero;
  bool _navFired = false;

  /// Floating controls visibility. Auto-hides when a stylus takes the
  /// canvas (full-bleed touchscreen feel); chevron handle brings it back.
  bool _chromeVisible = true;
  bool _dragging = false; // DRAG mode: button currently held
  Offset? _lastDragPoint;

  /// CURSOR mode: tracked pointer position in normalized video coords.
  /// Authoritative because every move we send is absolute.
  Offset _cursor = const Offset(0.5, 0.5);
  static const _cursorGain = 1.4;

  // --- Mac panel (phone): trackpad or Mac keyboard under the picture --------
  /// Portrait phone: the bottom part of the screen is a real trackpad, or
  /// the in-app Mac keyboard. Landscape: the keyboard floats over the picture.
  bool _macKeys = false;
  bool _padOn = true;

  /// Landscape phone: the whole picture works as a trackpad (off = touch).
  bool _screenPad = true;

  /// Trackpad panel, Mac keyboard and side rail: only where a finger is the
  /// pointer. Desktop browsers and AI agents (text mode or a cloud browser)
  /// keep the picture with direct clicks, so nothing they rely on moves.
  bool get _phoneUi =>
      !_desktop &&
      !TextMode.on &&
      !ScreenViewer.classicLayout &&
      (ScreenViewer.touchOverride ?? _touch);
  static final bool _touch = touchScreen();

  bool _isPortrait(BuildContext c) {
    final sz = MediaQuery.sizeOf(c);
    return _virtualTurns == 0 && sz.height > sz.width;
  }

  /// Height reserved under the picture (portrait only).
  double _panelHeight(BuildContext c) {
    if (!_phoneUi || !_isPortrait(c)) return 0;
    if (!_padOn && !_macKeys) return 0;
    final w = MediaQuery.sizeOf(c).width;
    return MacKeyboard.heightFor(w) +
        AppStrip.height +
        MediaQuery.paddingOf(c).bottom;
  }

  // --- app strip, Quick Open, dictation, auto keyboard -----------------------
  bool _listening = false;
  String _partial = '';
  bool _dictated = false; // a final phrase landed this session (add a space)

  /// The keyboard opened itself for a Mac text field (so it may close itself).
  bool _autoOpened = false;
  DateTime _userHidAt = DateTime.fromMillisecondsSinceEpoch(0);

  void _onFront() {
    if (!mounted || !_phoneUi) return;
    final text = engine.front.value?['text'] == true;
    setState(() {
      if (text &&
          !_macKeys &&
          DateTime.now().difference(_userHidAt) > const Duration(seconds: 3)) {
        _macKeys = true;
        _autoOpened = true;
      } else if (!text && _macKeys && _autoOpened) {
        _macKeys = false;
        _autoOpened = false;
      }
    });
  }

  List<AppKey> get _appKeys => appKeysFor('${engine.front.value?['bid'] ?? ''}',
      os: '${engine.hostInfo?['os'] ?? 'macos'}');

  Widget _appStrip(BuildContext c) => ValueListenableBuilder(
        valueListenable: engine.front,
        builder: (_, fx, __) => AppStrip(
          keys: _appKeys,
          appName: fx?['name'] as String?,
          onKey: (k) {
            _autoOpened = false;
            _macKey(k.key, k.mods);
          },
          onQuickOpen: () => _quickOpen(c),
          onMic: _dictate,
          listening: _listening,
        ),
      );

  void _quickOpen(BuildContext c) => showAppSwitcherSheet(c, engine,
      quick: QuickOpenActions(type: _macText, key: _macKey));

  void _dictate() {
    HapticFeedback.mediumImpact();
    if (_listening) {
      Dictation.stop();
      setState(() => _listening = false);
      return;
    }
    final ok = Dictation.start(
      onFinal: (t) {
        final text = t.trim();
        if (text.isEmpty) return;
        _macText(_dictated ? ' $text' : text);
        _dictated = true;
        if (mounted) setState(() => _partial = '');
      },
      onPartial: (p) {
        if (mounted) setState(() => _partial = p);
      },
      onEnd: () {
        if (!mounted) return;
        setState(() {
          _listening = false;
          _partial = '';
        });
      },
      onError: (e) {
        if (!mounted) return;
        setState(() => _listening = false);
        if (e == 'not-allowed' || e == 'service-not-allowed') {
          _useSystemMic();
        }
      },
    );
    if (ok) {
      setState(() {
        _listening = true;
        _dictated = false;
      });
    } else {
      _useSystemMic();
    }
  }

  /// No speech API here: open the phone's own keyboard, whose mic key
  /// dictates straight into the computer through the capture field.
  void _useSystemMic() {
    _keyboardFocus.requestFocus();
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(
      content: Text('Tap the mic on your phone keyboard to dictate'),
      duration: Duration(seconds: 3),
    ));
  }

  Widget _dictationCaption() => IgnorePointer(
        child: Center(
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 24),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: const Color(0xE61C1C1E),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.mic_rounded, size: 16, color: Color(0xFF0A84FF)),
              const SizedBox(width: 8),
              Flexible(
                child: Text(_partial.isEmpty ? 'Listening…' : _partial,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 14)),
              ),
            ]),
          ),
        ),
      );

  void _padMove(Offset delta) {
    final r = _fittedVideoRect();
    if (r.width == 0 || r.height == 0) return;
    setState(() {
      _cursor = Offset(
        (_cursor.dx + delta.dx / (r.width * _scale)).clamp(0.0, 1.0),
        (_cursor.dy + delta.dy / (r.height * _scale)).clamp(0.0, 1.0),
      );
    });
    engine.sendInput(InputMsg.pointerMove(_cursor.dx, _cursor.dy));
  }

  void _padClick(int button) {
    engine.sendInput(
        InputMsg.tap(_cursor.dx, _cursor.dy, button: button == 1 ? 2 : 0));
  }

  void _padScroll(Offset delta) {
    final r = _fittedVideoRect();
    final vw = engine.pictureSize.width;
    final vh = engine.pictureSize.height;
    if (r.width == 0 || r.height == 0 || vw == 0 || vh == 0) return;
    // Natural scrolling: content follows the fingers, in real screen pixels.
    final k = (vw / r.width + vh / r.height) / 2;
    engine.sendInput(InputMsg.scroll(-delta.dx * k, -delta.dy * k));
  }

  void _padDrag(bool down) {
    engine.sendInput(
        InputMsg.pointerButton(_cursor.dx, _cursor.dy, 0, down: down));
  }

  void _padSwipe(AxisDirection d) {
    switch (d) {
      case AxisDirection.left:
        engine.switchDesktop(next: true);
      case AxisDirection.right:
        engine.switchDesktop(next: false);
      case AxisDirection.up:
        engine.missionControl();
      case AxisDirection.down:
        engine.showAppWindows();
    }
  }

  void _padPinch(double delta) {
    if (_viewSize == Size.zero) return;
    setState(() {
      final c = Offset(_viewSize.width / 2, _viewSize.height / 2);
      final newScale = (_scale * delta).clamp(_baseScale, 8.0);
      final anchor = (c - _offset) / _scale;
      _offset = c - anchor * newScale;
      _scale = newScale;
      _clampOffset();
    });
  }

  void _macText(String text) => engine.sendInput(InputMsg.text(text));

  void _macKey(String key, List<String> mods) {
    // A Windows or Linux computer: the Mac keyboard's cmd means Ctrl there,
    // so cmd+C copies wherever the shortcut lands.
    final os = engine.hostInfo?['os'];
    if (os == 'windows' || os == 'linux') {
      mods = {for (final m in mods) m == 'meta' ? 'ctrl' : m}.toList();
    }
    engine.sendInput(InputMsg.key(key, modifiers: mods, down: true));
    engine.sendInput(InputMsg.key(key, modifiers: mods, down: false));
  }

  void _toggleMacKeys() {
    HapticFeedback.lightImpact();
    _autoOpened = false;
    if (_macKeys) _userHidAt = DateTime.now();
    setState(() => _macKeys = !_macKeys);
  }

  Widget _macKeyboard() => MacKeyboard(
        onText: (t) {
          _autoOpened = false;
          _macText(t);
        },
        onKey: (k, m) {
          _autoOpened = false;
          _macKey(k, m);
        },
        onHide: _toggleMacKeys,
        onMic: _dictate,
      );

  Widget _padCorner(IconData icon, String label, VoidCallback onTap) =>
      Semantics(
        button: true,
        label: label,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: SizedBox(
            width: 48,
            height: 48,
            child: Icon(icon, size: 22, color: Colors.white54),
          ),
        ),
      );

  /// Landscape phone: one slim column of controls on the right edge instead
  /// of the top bar and the bottom pill.
  Widget _rail(BuildContext c) {
    final inset = MediaQuery.paddingOf(c);
    Widget gap() => const SizedBox(height: 6);
    return Positioned(
      right: 6 + inset.right,
      top: 6 + inset.top,
      bottom: 6 + inset.bottom + _bottomObscured,
      child: _chrome(Center(
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            _glassButton(
              icon: Icons.arrow_back,
              label: 'Go back',
              onTap: () => Navigator.of(c).maybePop(),
            ),
            gap(),
            _glassButton(
              icon: _macKeys ? Icons.keyboard_hide : Icons.keyboard,
              label: _macKeys ? 'Hide Mac keyboard' : 'Show Mac keyboard',
              toggled: _macKeys,
              onTap: _toggleMacKeys,
            ),
            gap(),
            _glassButton(
              icon: _screenPad
                  ? Icons.touch_app_rounded
                  : Icons.ads_click_rounded,
              label: _screenPad
                  ? 'Use touch: tap where you want to click'
                  : 'Use the screen as a trackpad',
              toggled: !_screenPad,
              onTap: () => setState(() => _screenPad = !_screenPad),
            ),
            gap(),
            _glassButton(
              icon: Icons.search_rounded,
              label: 'Quick Open',
              onTap: () => _quickOpen(c),
            ),
            gap(),
            _glassButton(
              icon: _listening ? Icons.mic_rounded : Icons.mic_none_rounded,
              label: _listening ? 'Stop dictation' : 'Dictate',
              toggled: _listening,
              onTap: _dictate,
            ),
            gap(),
            _glassButton(
              icon: Icons.apps_rounded,
              label: 'Open app dock',
              onTap: () => showAppSwitcherSheet(c, engine),
            ),
            gap(),
            _glassButton(
              icon: Icons.monitor,
              label: 'Choose display or desktop',
              onTap: _showScreensSheet,
            ),
            gap(),
            _glassButton(
              icon: Icons.more_horiz_rounded,
              label: 'Actions',
              onTap: () => showViewerActions(c, engine),
            ),
            if (_landscapeOn) ...[
              gap(),
              _glassButton(
                icon: Icons.stay_current_portrait_rounded,
                label: 'Use portrait view',
                toggled: true,
                onTap: _toggleRotate,
              ),
            ],
          ]),
        ),
      )),
    );
  }

  /// Portrait bottom panel: trackpad with corner keys, or the Mac keyboard.
  Widget _macPanel(BuildContext c, double h) {
    final bottom = MediaQuery.paddingOf(c).bottom;
    return Container(
      height: h,
      color: const Color(0xFF0B0B0C),
      padding: EdgeInsets.only(bottom: bottom),
      child: Column(children: [
        _appStrip(c),
        Expanded(
            child: _macKeys
                ? _macKeyboard()
                : Padding(
                    padding: const EdgeInsets.fromLTRB(10, 8, 10, 6),
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: TrackpadSurface(
                            onMove: _padMove,
                            onClick: _padClick,
                            onScroll: _padScroll,
                            onDragStart: () => _padDrag(true),
                            onDragEnd: () => _padDrag(false),
                            onSwipe3: _padSwipe,
                            onPinch: _padPinch,
                          ),
                        ),
                        Positioned(
                          left: 2,
                          bottom: 2,
                          child: _padCorner(Icons.keyboard_rounded,
                              'Show Mac keyboard', _toggleMacKeys),
                        ),
                        Positioned(
                          right: 2,
                          bottom: 2,
                          child: _padCorner(
                              Icons.expand_more_rounded,
                              'Hide trackpad',
                              () => setState(() => _padOn = false)),
                        ),
                      ],
                    ),
                  )),
      ]),
    );
  }

  // --- keyboard state -------------------------------------------------------
  final _keyboardFocus = FocusNode();
  final _textController = TextEditingController(text: _kSentinel);
  bool _keyboardVisible = false;
  final _activeModifiers = <String>{};
  bool _shiftLatched = false;

  /// Sentinel char kept in the hidden field so backspace is observable
  /// (field text shrinking below the sentinel == backspace pressed).
  static const _kSentinel = '​';

  // --- desktop (Mac-to-Mac) input -------------------------------------------

  /// Desktop remote: real mouse + physical keyboard instead of the touch
  /// gesture stack. The touch path is untouched — this is a parallel branch.
  /// Desktop browsers count too (AnyDesk-style mouse and real keyboard);
  /// only touch screens and text mode get the touch stack.
  static bool get _desktop =>
      (!kIsWeb &&
          (defaultTargetPlatform == TargetPlatform.macOS ||
              defaultTargetPlatform == TargetPlatform.windows ||
              defaultTargetPlatform == TargetPlatform.linux)) ||
      (kIsWeb && !TextMode.on && !(ScreenViewer.touchOverride ?? _touch));

  final _desktopFocus = FocusNode(debugLabel: 'tether-desktop-keys');

  /// Keys currently held (avoid duplicate downs from OS auto-repeat).
  final _heldKeys = <String>{};

  /// Map a physical key event onto the wire protocol. Text characters ride
  /// InputMsg.text (IME-correct); control/navigation/shortcut keys ride
  /// InputMsg.key with live modifiers.
  KeyEventResult _onDesktopKey(FocusNode node, KeyEvent event) {
    if (event is KeyRepeatEvent) {
      // Let the HOST's own auto-repeat handle held keys for nav keys, but
      // repeat characters explicitly (host never sees our key-down long
      // enough to repeat).
      final ch = event.character;
      if (ch != null && ch.isNotEmpty && !_desktopModsActive) {
        engine.sendInput(InputMsg.text(ch));
      }
      return KeyEventResult.handled;
    }
    final down = event is KeyDownEvent;
    final key = event.logicalKey;

    // Pure modifier presses: nothing to send — modifiers are attached to the
    // next real key from HardwareKeyboard state.
    if (_modifierKeys.contains(key)) return KeyEventResult.handled;

    final portable = _portableOf(key);
    if (portable != null) {
      final name = _heldName(key, portable);
      if (down) {
        if (!_heldKeys.add(name)) return KeyEventResult.handled;
      } else {
        _heldKeys.remove(name);
      }
      engine.sendInput(
          InputMsg.key(portable, modifiers: _desktopMods, down: down));
      return KeyEventResult.handled;
    }

    // Printable characters. With modifiers held (⌘C etc) send as key events;
    // otherwise as text so the host IME composes correctly.
    // Browsers leave character empty for cmd+letter: use the key's label.
    final label = key.keyLabel;
    final ch = event.character ??
        (_desktopModsActive && label.length == 1 ? label.toLowerCase() : null);
    if (down && ch != null && ch.isNotEmpty) {
      if (_desktopModsActive) {
        final k = ch.toLowerCase();
        engine.sendInput(InputMsg.key(k, modifiers: _desktopMods, down: true));
        engine.sendInput(InputMsg.key(k, modifiers: _desktopMods, down: false));
      } else {
        engine.sendInput(InputMsg.text(ch));
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.handled;
  }

  String _heldName(LogicalKeyboardKey key, String portable) =>
      '${key.keyId}:$portable';

  static final _modifierKeys = <LogicalKeyboardKey>{
    LogicalKeyboardKey.controlLeft,
    LogicalKeyboardKey.controlRight,
    LogicalKeyboardKey.altLeft,
    LogicalKeyboardKey.altRight,
    LogicalKeyboardKey.shiftLeft,
    LogicalKeyboardKey.shiftRight,
    LogicalKeyboardKey.metaLeft,
    LogicalKeyboardKey.metaRight,
  };

  List<String> get _desktopMods {
    final p = HardwareKeyboard.instance;
    // Mac keyboard driving a Windows or Linux computer: cmd is Ctrl there.
    final os = engine.hostInfo?['os'];
    final cmdIsCtrl = defaultTargetPlatform == TargetPlatform.macOS &&
        (os == 'windows' || os == 'linux');
    return {
      if (p.isControlPressed) 'ctrl',
      if (p.isAltPressed) 'alt',
      if (p.isShiftPressed) 'shift',
      if (p.isMetaPressed) cmdIsCtrl ? 'ctrl' : 'meta',
    }.toList();
  }

  /// Shift alone shouldn't force key-event mode (it's how you type capitals).
  bool get _desktopModsActive {
    final p = HardwareKeyboard.instance;
    return p.isControlPressed || p.isAltPressed || p.isMetaPressed;
  }

  static String? _portableOf(LogicalKeyboardKey k) {
    if (k == LogicalKeyboardKey.enter) return PortableKey.enter;
    if (k == LogicalKeyboardKey.escape) return PortableKey.escape;
    if (k == LogicalKeyboardKey.backspace) return PortableKey.backspace;
    if (k == LogicalKeyboardKey.delete) return PortableKey.delete;
    if (k == LogicalKeyboardKey.tab) return PortableKey.tab;
    if (k == LogicalKeyboardKey.arrowUp) return PortableKey.up;
    if (k == LogicalKeyboardKey.arrowDown) return PortableKey.down;
    if (k == LogicalKeyboardKey.arrowLeft) return PortableKey.left;
    if (k == LogicalKeyboardKey.arrowRight) return PortableKey.right;
    if (k == LogicalKeyboardKey.home) return PortableKey.home;
    if (k == LogicalKeyboardKey.end) return PortableKey.end;
    if (k == LogicalKeyboardKey.pageUp) return PortableKey.pageUp;
    if (k == LogicalKeyboardKey.pageDown) return PortableKey.pageDown;
    return null;
  }

  // --- desktop mouse ---------------------------------------------------------

  void _onDesktopPointerHover(PointerHoverEvent e) {
    _followPointer(e.localPosition);
    final v = _toVideo(e.localPosition);
    if (v != null) engine.sendInput(InputMsg.pointerMove(v.dx, v.dy));
  }

  void _onDesktopPointerDown(PointerDownEvent e) {
    _desktopFocus.requestFocus();
    final v = _toVideo(e.localPosition);
    if (v == null) return;
    engine.sendInput(
        InputMsg.pointerButton(v.dx, v.dy, _wireButton(e.buttons), down: true));
  }

  void _onDesktopPointerMoveDragging(PointerMoveEvent e) {
    final v = _toVideo(e.localPosition);
    if (v != null) engine.sendInput(InputMsg.pointerMove(v.dx, v.dy));
  }

  void _onDesktopPointerUp(PointerUpEvent e) {
    final v = _toVideo(e.localPosition);
    if (v == null) return;
    // e.buttons is 0 by the time up fires; remember nothing — release all
    // three is wasteful, releasing left is wrong for right-drags. Track it:
    engine.sendInput(
        InputMsg.pointerButton(v.dx, v.dy, _lastWireButton, down: false));
  }

  int _lastWireButton = 0;

  int _wireButton(int flutterButtons) {
    final b = (flutterButtons & kSecondaryMouseButton) != 0
        ? 2
        : (flutterButtons & kMiddleMouseButton) != 0
            ? 1
            : 0;
    _lastWireButton = b;
    return b;
  }

  // Trackpad on a computer: two fingers scroll the remote screen; a pinch
  // zooms the picture here (native apps get pan/zoom events, browsers send
  // a pinch as a scale signal).
  double _pzStartScale = 1;
  bool _pzZooming = false;

  void _zoomAt(Offset at, double newScale) {
    setState(() {
      newScale = newScale.clamp(_baseScale, 8.0);
      final anchor = (at - _offset) / _scale;
      _offset = at - anchor * newScale;
      _scale = newScale;
      _clampOffset();
    });
  }

  void _onPanZoomStart(PointerPanZoomStartEvent e) {
    _pzStartScale = _scale;
    _pzZooming = false;
  }

  void _onPanZoomUpdate(PointerPanZoomUpdateEvent e) {
    if (_pzZooming || (e.scale - 1).abs() > 0.04) {
      _pzZooming = true;
      _zoomAt(e.localPosition, _pzStartScale * e.scale);
      return;
    }
    engine.sendInput(InputMsg.scroll(-e.panDelta.dx, -e.panDelta.dy));
  }

  /// Zoomed in: the picture follows the pointer, like macOS zoom, so every
  /// corner is reachable without a separate pan gesture.
  void _followPointer(Offset p) {
    if (_scale <= _baseScale * 1.01 || _viewSize == Size.zero) return;
    final r = _fittedVideoRect();
    final w = r.width * _scale, h = r.height * _scale;
    final fx = (p.dx / _viewSize.width).clamp(0.0, 1.0);
    final fy = (p.dy / _viewSize.height).clamp(0.0, 1.0);
    final next = Offset(
      w > _viewSize.width
          ? -r.left * _scale - (w - _viewSize.width) * fx
          : _offset.dx,
      h > _viewSize.height
          ? -r.top * _scale - (h - _viewSize.height) * fy
          : _offset.dy,
    );
    if ((next - _offset).distance > 0.5) setState(() => _offset = next);
  }

  void _onDesktopScroll(PointerSignalEvent e) {
    if (e is PointerScaleEvent) {
      _zoomAt(e.localPosition, _scale * e.scale);
      return;
    }
    if (e is! PointerScrollEvent) return;
    // Wheel delta is already in logical pixels; host scrolls pixel-precise.
    engine.sendInput(InputMsg.scroll(e.scrollDelta.dx, e.scrollDelta.dy));
  }

  /// Safe-area insets for the floating chrome only (video is full-bleed).
  EdgeInsets get _inset => MediaQuery.paddingOf(context);

  @override
  void initState() {
    super.initState();
    engine.addListener(_refresh);
    engine.front.addListener(_onFront);
    engine.renderer.addListener(_onRenderer);
    _armSlowTimer();
    _watchFrames();
    _startFreezeWatch();
    engine.setScreenView(true); // start capture — we're watching now
    // Desktop browser: right click belongs to the remote computer.
    if (kIsWeb && _desktop) BrowserContextMenu.disableContextMenu();
    // Immersive while watching: no status/navigation bars over the screen.
    if (!kIsWeb && !_desktop) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    }
    // Keyboard up (focus gained by tapping the capture field) → show the key
    // bar. Keyboard dismissed by the OS (iOS "done", swipe) → keep the bar so
    // the modifiers stay reachable; the button/TYPE chip re-raises it.
    _keyboardFocus.addListener(() {
      if (!mounted) return;
      setState(() {
        if (_keyboardFocus.hasFocus) _keyboardVisible = true;
      });
    });
  }

  bool _hadVideo = false;

  void _refresh() => setState(() {
        // Track (re)negotiated after a reconnect: wait for NEW frames again.
        if (engine.hasVideo && !_hadVideo) _watchFrames();
        _hadVideo = engine.hasVideo;
        if (!engine.hasVideo) _framesFlowing = false;
        // Picture lost (reconnect / display switch): restart the slow-check.
        if (!_hasPicture && _waitTick == null && !_slow) _armSlowTimer();
      });

  @override
  void dispose() {
    _releaseRotation();
    if (!kIsWeb && !_desktop) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    engine.renderer.removeListener(_onRenderer);
    _waitTick?.cancel();
    _framePoll?.cancel();
    _freezeTick?.cancel();
    engine.setScreenView(false); // stop capture so host DRM playback works
    if (kIsWeb && _desktop) BrowserContextMenu.enableContextMenu();
    engine.removeListener(_refresh);
    engine.front.removeListener(_onFront);
    if (_listening) Dictation.stop();
    _keyboardFocus.dispose();
    _desktopFocus.dispose();
    _textController.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // Coordinate mapping: widget point -> normalized [0,1] video coordinates.
  // The video is contain-fit inside the view, then scaled by _scale and
  // shifted by _offset. Invert that chain.
  // ---------------------------------------------------------------------------

  /// The box the video is laid out in (== what input mapping assumes).
  Size get _fitBox => _fitSize == Size.zero ? _viewSize : _fitSize;

  Rect _fittedVideoRect() {
    final fitSz = _fitBox;
    final vw = engine.pictureSize.width;
    final vh = engine.pictureSize.height;
    if (vw == 0 || vh == 0 || fitSz == Size.zero) {
      return Offset.zero & fitSz;
    }
    final viewAspect = fitSz.width / fitSz.height;
    final videoAspect = vw / vh;
    double fw, fh;
    if (videoAspect > viewAspect) {
      fw = fitSz.width;
      fh = fw / videoAspect;
    } else {
      fh = fitSz.height;
      fw = fh * videoAspect;
    }
    return Rect.fromLTWH(
        (fitSz.width - fw) / 2, (fitSz.height - fh) / 2, fw, fh);
  }

  /// Widget-space point -> normalized video coords, or null if outside video.
  Offset? _toVideo(Offset p) {
    final c = (p - _offset) / _scale; // undo zoom/pan -> content space
    final r = _fittedVideoRect();
    if (r.width == 0 || r.height == 0) return null;
    final nx = (c.dx - r.left) / r.width;
    final ny = (c.dy - r.top) / r.height;
    if (nx < 0 || nx > 1 || ny < 0 || ny > 1) return null;
    return Offset(nx, ny);
  }

  /// Keep the VIDEO (not the letterboxed view) covering the screen: per
  /// axis, if the scaled video is larger than the view it may pan but never
  /// reveal black beyond its edge; if smaller it stays centred.
  void _clampOffset() {
    final r = _fittedVideoRect();
    double axis(double off, double viewSpan, double start, double span,
        [double extra = 0]) {
      final scaled = span * _scale;
      if (scaled <= viewSpan + 0.5 && extra == 0) {
        return (viewSpan - scaled) / 2 - start * _scale;
      }
      final maxOff = -start * _scale;
      // `extra` = view height hidden under the keyboard/key bar: allow the
      // bottom of the picture to be pushed up above it.
      final minOff = viewSpan - extra - (start + span) * _scale;
      return off.clamp(minOff < maxOff ? minOff : maxOff, maxOff);
    }

    _offset = Offset(
      axis(_offset.dx, _viewSize.width, r.left, r.width),
      axis(_offset.dy, _viewSize.height, r.top, r.height, _bottomObscured),
    );
  }

  /// Bottom edge of the part of the view the user can actually see (above
  /// the keyboard and key bar). However the keyboard is reported — as
  /// viewInsets or as the view itself shrinking — when that edge moves, slide
  /// the picture by the same amount, like a native app pushing content above
  /// the keyboard. Zoom is untouched, so what you were looking at stays put.
  double? _lastVisibleBottom;
  void _followVisibleBottom(bool refitting) {
    final vb = _viewSize.height - _bottomObscured;
    final last = _lastVisibleBottom;
    _lastVisibleBottom = vb;
    if (refitting || last == null || (vb - last).abs() < 0.5) return;
    final delta = vb - last;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      setState(() {
        _offset = _offset.translate(0, delta);
        _clampOffset();
      });
    });
  }

  /// Height of the view covered by the soft keyboard + key bar (overlays).
  double _bottomObscured = 0;
  static const double _keyBarHeight = 60;

  // --- Fill (borderless) ------------------------------------------------------

  /// Fill = edge-to-edge, no black bars: the "contain" video zoomed just
  /// enough to cover the screen. Built on the zoom/pan transform, so touch
  /// mapping stays exact and the cropped edges are one drag away.
  bool _fill = true;
  String? _fitKey;

  double get _baseScale {
    if (!_fill) return 1.0;
    final r = _fittedVideoRect();
    if (r.width <= 0 || r.height <= 0) return 1.0;
    final f = _fitSize == Size.zero ? _viewSize : _fitSize;
    final cover = [f.width / r.width, f.height / r.height]
        .reduce((a, b) => a > b ? a : b);
    return cover.clamp(1.0, 6.0);
  }

  void _applyBase() {
    _scale = _baseScale;
    _offset = Offset.zero;
    _clampOffset();
  }

  /// Re-fit when the video size or the view changes (rotation, display
  /// switch) — unless the user has zoomed in past the base.
  void _maybeRefit() {
    final key =
        '${engine.pictureSize.width.round()}x${engine.pictureSize.height.round()}'
        '@${_fitSize.width.round()}x${_fitSize.height.round()}';
    if (key == _fitKey) return;
    final videoChanged = _fitKey == null ||
        !_fitKey!.startsWith(
            '${engine.pictureSize.width.round()}x${engine.pictureSize.height.round()}@');
    _fitKey = key;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // New picture size (display switch) or a real view change (rotation):
      // reset to the base fit. Otherwise keep the zoom, just re-clamp.
      setState(videoChanged || _pendingRefit ? _applyBase : _clampOffset);
      _pendingRefit = false;
    });
  }

  bool _pendingRefit = false;

  // --- manual rotate ----------------------------------------------------------
  /// 0 = follow the device. 1 = UI rotated a quarter turn by us, used when
  /// the platform refuses an orientation lock (iOS Safari, auto-rotate off).
  int _virtualTurns = 0;
  bool _landscapeOn = false;

  /// Leaving the viewer must not leave the whole app stuck in landscape.
  void _releaseRotation() {
    if (_landscapeOn) unawaited(lockLandscape(false));
  }

  Future<void> _toggleRotate() async {
    HapticFeedback.selectionClick();
    if (_landscapeOn) {
      setState(() {
        _landscapeOn = false;
        _virtualTurns = 0;
      });
      await lockLandscape(false);
      return;
    }
    setState(() => _landscapeOn = true);
    // The OS may never answer (some browsers leave the promise pending), so
    // don't wait on it: give the device ~600 ms to actually turn, then rotate
    // the viewer ourselves so the button always works. If the real rotation
    // arrives later, build() drops the virtual turn (no double rotation).
    final lock = lockLandscape(true);
    // Answered after the user turned it off or left: undo it.
    unawaited(lock.then((done) {
      if (done && (!mounted || !_landscapeOn)) unawaited(lockLandscape(false));
    }));
    final ok = await Future.any([
      lock,
      Future<bool>.delayed(const Duration(milliseconds: 600), () => false),
    ]);
    if (ok) await Future<void>.delayed(const Duration(milliseconds: 600));
    if (!mounted || !_landscapeOn) return;
    final size = MediaQuery.sizeOf(context);
    if (!ok || size.height > size.width) {
      setState(() => _virtualTurns = 1);
    }
  }

  void _toggleFill() {
    HapticFeedback.selectionClick();
    setState(() {
      _fill = !_fill;
      _applyBase();
    });
  }

  void _resetZoom() => setState(_applyBase);

  // ---------------------------------------------------------------------------
  // Gestures
  // ---------------------------------------------------------------------------

  void _onScaleStart(ScaleStartDetails d) {
    if (_stylusPointer != null) return; // pen owns the canvas
    _navAccum = Offset.zero;
    _navFired = false;
    _startScale = _scale;
    _startOffset = _offset;
    _startFocal = d.localFocalPoint;
    if (d.pointerCount == 1 && _mode == _TouchMode.drag) {
      final v = _toVideo(d.localFocalPoint);
      if (v != null) {
        engine.sendInput(InputMsg.pointerButton(v.dx, v.dy, 0, down: true));
        _dragging = true;
        _lastDragPoint = d.localFocalPoint;
        HapticFeedback.selectionClick();
      }
    }
  }

  void _onScaleUpdate(ScaleUpdateDetails d) {
    if (_stylusPointer != null) return;

    // 3+ fingers: system navigation gestures (macOS Spaces / Mission
    // Control), NOT pinch. Accumulate travel, fire once per gesture.
    if (d.pointerCount >= 3) {
      _navAccum += d.focalPointDelta;
      if (!_navFired) {
        const thresh = 60.0;
        if (d.pointerCount == 3 && _navAccum.dx.abs() > thresh) {
          engine.switchDesktop(next: _navAccum.dx < 0); // swipe left = next
          _navFired = true;
          HapticFeedback.mediumImpact();
        } else if (d.pointerCount >= 4 && _navAccum.dy.abs() > thresh) {
          if (_navAccum.dy < 0) {
            engine.missionControl(); // 4-finger up
          } else {
            engine.showAppWindows(); // 4-finger down
          }
          _navFired = true;
          HapticFeedback.mediumImpact();
        }
      }
      return;
    }

    if (d.pointerCount == 2) {
      // Pinch zoom + pan, focal-anchored (Photos-app feel).
      setState(() {
        final newScale = (_startScale * d.scale).clamp(1.0, 8.0);
        // Content point under the starting focal:
        final anchor = (_startFocal - _startOffset) / _startScale;
        _offset = d.localFocalPoint - anchor * newScale;
        _scale = newScale;
        _clampOffset();
      });
      return;
    }
    // One finger:
    switch (_mode) {
      case _TouchMode.touch:
        // Touchscreen scroll, 1:1 with content: map finger travel (widget px)
        // to real screen pixels via the video scale, so the page tracks the
        // finger exactly. Host injects PIXEL-unit scroll (not wheel notches),
        // killing the old dead-zone / overshoot feel.
        final r = _fittedVideoRect();
        final vw = engine.pictureSize.width;
        final vh = engine.pictureSize.height;
        if (r.width > 0 && r.height > 0 && vw > 0 && vh > 0) {
          final kx = vw / (r.width * _scale);
          final ky = vh / (r.height * _scale);
          engine.sendInput(InputMsg.scroll(
              -d.focalPointDelta.dx * kx, -d.focalPointDelta.dy * ky));
        }
      case _TouchMode.cursor:
        // Trackpad glide with gain, relative to the zoomed video size.
        final r = _fittedVideoRect();
        if (r.width == 0 || r.height == 0) return;
        setState(() {
          _cursor = Offset(
            (_cursor.dx +
                    d.focalPointDelta.dx * _cursorGain / (r.width * _scale))
                .clamp(0.0, 1.0),
            (_cursor.dy +
                    d.focalPointDelta.dy * _cursorGain / (r.height * _scale))
                .clamp(0.0, 1.0),
          );
        });
        engine.sendInput(InputMsg.pointerMove(_cursor.dx, _cursor.dy));
      case _TouchMode.drag:
        if (_dragging) {
          final v = _toVideo(d.localFocalPoint);
          if (v != null) engine.sendInput(InputMsg.pointerMove(v.dx, v.dy));
          _lastDragPoint = d.localFocalPoint;
        }
    }
  }

  void _onScaleEnd(ScaleEndDetails d) {
    if (_dragging) {
      final v = _lastDragPoint != null ? _toVideo(_lastDragPoint!) : null;
      engine.sendInput(
          InputMsg.pointerButton(v?.dx ?? 0.5, v?.dy ?? 0.5, 0, down: false));
      _dragging = false;
      _lastDragPoint = null;
      HapticFeedback.selectionClick();
    }
  }

  void _onTapUp(TapUpDetails d) {
    if (_mode == _TouchMode.cursor) {
      // Trackpad semantics: tap clicks wherever the pointer is.
      engine.sendInput(InputMsg.tap(_cursor.dx, _cursor.dy));
    } else {
      final v = _toVideo(d.localPosition);
      if (v == null) return;
      engine.sendInput(InputMsg.tap(v.dx, v.dy));
    }
    HapticFeedback.lightImpact();
  }

  void _onLongPressStart(LongPressStartDetails d) {
    if (_mode == _TouchMode.cursor) {
      engine.sendInput(InputMsg.tap(_cursor.dx, _cursor.dy, button: 2));
    } else {
      final v = _toVideo(d.localPosition);
      if (v == null) return;
      engine.sendInput(InputMsg.tap(v.dx, v.dy, button: 2));
    }
    HapticFeedback.mediumImpact();
  }

  // ---------------------------------------------------------------------------
  // Keyboard
  // ---------------------------------------------------------------------------

  List<String> get _mods => [
        ..._activeModifiers,
        if (_shiftLatched) 'shift',
      ];

  void _sendKey(String key) {
    final mods = _mods;
    engine.sendInput(InputMsg.key(key, modifiers: mods, down: true));
    engine.sendInput(InputMsg.key(key, modifiers: mods, down: false));
    _releaseOneShotModifiers();
  }

  void _releaseOneShotModifiers() {
    if (_activeModifiers.isNotEmpty || _shiftLatched) {
      setState(() {
        _activeModifiers.clear();
        _shiftLatched = false;
      });
    }
  }

  void _onTyped(String value) {
    // Diff against the sentinel to recover what the user actually did.
    if (value.length < _kSentinel.length) {
      // Backspace ate the sentinel.
      _sendKey(PortableKey.backspace);
    } else if (value.length > _kSentinel.length) {
      final typed = value.substring(_kSentinel.length);
      if (_mods.isNotEmpty) {
        // Modifier combo: send each char as a key event (⌘C etc).
        for (final ch in typed.characters) {
          _sendKey(ch.toLowerCase());
        }
      } else {
        engine.sendInput(InputMsg.text(typed));
      }
    }
    _textController.value = const TextEditingValue(
      text: _kSentinel,
      selection: TextSelection.collapsed(offset: _kSentinel.length),
    );
  }

  // ---------------------------------------------------------------------------
  // UI
  // ---------------------------------------------------------------------------

  // --- stylus (Apple Pencil & friends) ---------------------------------------

  bool _isStylus(PointerEvent e) =>
      e.kind == PointerDeviceKind.stylus ||
      e.kind == PointerDeviceKind.invertedStylus;

  void _onStylusDown(PointerDownEvent e) {
    if (!_isStylus(e)) return;
    final v = _toVideo(e.localPosition);
    if (v == null) return;
    _stylusPointer = e.pointer;
    // Barrel button (Pencil Pro squeeze / USI side button) = right click.
    _stylusRightClick = (e.buttons & kSecondaryButton) != 0 ||
        (e.buttons & kPrimaryStylusButton) != 0 ||
        e.kind == PointerDeviceKind.invertedStylus;
    setState(() => _chromeVisible = false); // pen in hand: full canvas
    engine.sendInput(InputMsg.pointerMove(v.dx, v.dy));
    engine.sendInput(InputMsg.pointerButton(
        v.dx, v.dy, _stylusRightClick ? 2 : 0,
        down: true));
  }

  void _onStylusMove(PointerMoveEvent e) {
    if (e.pointer != _stylusPointer) return;
    final v = _toVideo(e.localPosition);
    if (v == null) return;
    engine.sendInput(InputMsg.pointerMove(v.dx, v.dy));
  }

  void _onStylusUp(PointerUpEvent e) {
    if (e.pointer != _stylusPointer) return;
    _stylusPointer = null;
    final v = _toVideo(e.localPosition);
    if (v != null) {
      engine.sendInput(InputMsg.pointerButton(
          v.dx, v.dy, _stylusRightClick ? 2 : 0,
          down: false));
    }
    _stylusRightClick = false;
  }

  void _onStylusCancel(PointerCancelEvent e) {
    if (e.pointer != _stylusPointer) return;
    _stylusPointer = null;
    _stylusRightClick = false;
  }

  /// Touch devices keep the gesture stack (modes, pinch zoom); desktop gets
  /// a 1:1 mouse + physical-keyboard layer — what you expect from AnyDesk.
  Widget _inputLayer({required Widget child}) {
    if (!_desktop) {
      return Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: _onStylusDown,
        onPointerMove: _onStylusMove,
        onPointerUp: _onStylusUp,
        onPointerCancel: _onStylusCancel,
        child: GestureDetector(
          // Touches need a place on the picture: not a button.
          excludeFromSemantics: true,
          behavior: HitTestBehavior.opaque,
          onScaleStart: _onScaleStart,
          onScaleUpdate: _onScaleUpdate,
          onScaleEnd: _onScaleEnd,
          onTapUp: _onTapUp,
          onLongPressStart: _onLongPressStart,
          child: child,
        ),
      );
    }
    return Focus(
      focusNode: _desktopFocus,
      autofocus: true,
      onKeyEvent: _onDesktopKey,
      child: MouseRegion(
        cursor: SystemMouseCursors.none, // host renders the real cursor
        child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerHover: _onDesktopPointerHover,
          onPointerDown: _onDesktopPointerDown,
          onPointerMove: _onDesktopPointerMoveDragging,
          onPointerUp: _onDesktopPointerUp,
          onPointerSignal: _onDesktopScroll,
          onPointerPanZoomStart: _onPanZoomStart,
          onPointerPanZoomUpdate: _onPanZoomUpdate,
          child: child,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // The soft keyboard (and the key bar) OVERLAY the video instead of
    // shrinking it. Shrinking changed the view size, which re-ran the fit and
    // threw away the user's zoom/pan (Android Chrome resizes the page for the
    // keyboard; iOS doesn't, so it only showed up on Android).
    // In manual landscape the keyboard rises along the rotated view's side,
    // not its bottom, so don't treat it as covering the bottom edge.
    final kbInset =
        _virtualTurns == 0 ? MediaQuery.viewInsetsOf(context).bottom : 0.0;
    if (_virtualTurns != 0) {
      final sz = MediaQuery.sizeOf(context);
      if (sz.width > sz.height) {
        // The device rotated for real after we fell back: undo ours.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _virtualTurns != 0) setState(() => _virtualTurns = 0);
        });
      }
    }
    _bottomObscured = kbInset + (_keyboardVisible ? _keyBarHeight : 0);
    final panelH = _panelHeight(context);
    final portrait = _isPortrait(context);
    final landscapeKeys = _phoneUi && _macKeys && !portrait;
    final landscapeKeysH = landscapeKeys
        ? MacKeyboard.heightFor(MediaQuery.sizeOf(context).width) +
            AppStrip.height
        : 0.0;
    if (landscapeKeys) _bottomObscured += landscapeKeysH;
    final rail = _phoneUi && !portrait;
    return Scaffold(
      backgroundColor: Colors.black,
      resizeToAvoidBottomInset: false,
      // Borderless: the video runs under the notch / home indicator; only
      // the floating chrome is inset (see _inset).
      // Manual landscape fallback: rotate the whole viewer a quarter turn.
      body: RotatedBox(
        quarterTurns: _virtualTurns,
        child: SizedBox.expand(
          child: Stack(
            children: [
              Positioned(
                left: 0,
                right: 0,
                top: 0,
                bottom: panelH,
                child: LayoutBuilder(builder: (context, constraints) {
                  _viewSize = Size(constraints.maxWidth, constraints.maxHeight);
                  final nf =
                      FitSize.next(_fitSize, _viewSize, touch: !_desktop);
                  if (nf.refit) _pendingRefit = true;
                  _fitSize = nf.size;
                  _followVisibleBottom(nf.refit);
                  if (engine.hasVideo && engine.pictureSize.width > 0) {
                    _maybeRefit();
                  }
                  return Stack(
                    children: [
                      // --- video, zoom/pan transformed --------------------------
                      Positioned.fill(
                        child: ClipRect(
                          child: _inputLayer(
                            child: Transform(
                              transform: Matrix4.translationValues(
                                      _offset.dx, _offset.dy, 0) *
                                  Matrix4.diagonal3Values(_scale, _scale, 1.0),
                              // Lay the video out in the PRESERVED fit box
                              // (_fitSize), anchored top-left, exactly as
                              // _fittedVideoRect() assumes for input mapping.
                              // When the soft keyboard shrinks the viewport the
                              // picture must not re-fit into the smaller area —
                              // otherwise taps land up to ~170 px off.
                              child: engine.hasVideo
                                  ? OverflowBox(
                                      alignment: Alignment.topLeft,
                                      minWidth: _fitBox.width,
                                      maxWidth: _fitBox.width,
                                      minHeight: _fitBox.height,
                                      maxHeight: _fitBox.height,
                                      child: engine.still != null
                                          ? RawImage(
                                              image: engine.still,
                                              fit: BoxFit.contain,
                                              filterQuality:
                                                  FilterQuality.medium)
                                          : RTCVideoView(
                                              engine.renderer,
                                              objectFit: RTCVideoViewObjectFit
                                                  .RTCVideoViewObjectFitContain,
                                            ),
                                    )
                                  : const SizedBox.expand(),
                            ),
                          ),
                        ),
                      ),
                      // --- loading state (until the first real frame) ----------
                      if (!_hasPicture) Positioned.fill(child: _waiting()),
                      // --- CURSOR-mode pointer dot ------------------------------
                      if (rail && _screenPad)
                        Positioned.fill(
                          child: TrackpadSurface(
                            bare: true,
                            onMove: _padMove,
                            onClick: _padClick,
                            onScroll: _padScroll,
                            onDragStart: () => _padDrag(true),
                            onDragEnd: () => _padDrag(false),
                            onSwipe3: _padSwipe,
                            onPinch: _padPinch,
                          ),
                        ),
                      if ((_mode == _TouchMode.cursor ||
                              panelH > 0 ||
                              (rail && _screenPad)) &&
                          engine.hasVideo)
                        Builder(builder: (_) {
                          final r = _fittedVideoRect();
                          final content = Offset(
                            r.left + _cursor.dx * r.width,
                            r.top + _cursor.dy * r.height,
                          );
                          final p = _offset + content * _scale;
                          return Positioned(
                            left: p.dx - 11,
                            top: p.dy - 11,
                            child: IgnorePointer(
                              child: Container(
                                width: 22,
                                height: 22,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  border:
                                      Border.all(color: Colors.white, width: 2),
                                  color: Colors.white24,
                                  boxShadow: const [
                                    BoxShadow(
                                        color: Colors.black45, blurRadius: 6)
                                  ],
                                ),
                              ),
                            ),
                          );
                        }),
                      // --- floating top bar -------------------------------------
                      if (rail) _rail(context),
                      if (!rail)
                        Positioned(
                          top: 8 + _inset.top,
                          left: 8 + _inset.left,
                          right: 8 + _inset.right,
                          child: _chrome(Row(
                            children: [
                              _glassButton(
                                icon: Icons.arrow_back,
                                label: 'Go back',
                                onTap: () => Navigator.of(context).maybePop(),
                              ),
                              // Scroll on narrow phones so touch targets stay full size.
                              const SizedBox(width: 8),
                              Expanded(
                                child: Align(
                                  alignment: Alignment.centerRight,
                                  child: SingleChildScrollView(
                                    scrollDirection: Axis.horizontal,
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        if (_scale > _baseScale * 1.01)
                                          _glassChip(
                                            label:
                                                '${(_scale / _baseScale).toStringAsFixed(1)}x',
                                            semanticLabel: 'Reset zoom',
                                            onTap: _resetZoom,
                                          ),
                                        const SizedBox(width: 8),
                                        if (!_desktop) ...[
                                          _glassButton(
                                            label: _landscapeOn
                                                ? 'Use portrait view'
                                                : 'Rotate to landscape',
                                            toggled: _landscapeOn,
                                            icon: _landscapeOn
                                                ? Icons
                                                    .stay_current_portrait_rounded
                                                : Icons.screen_rotation_rounded,
                                            onTap: _toggleRotate,
                                          ),
                                          const SizedBox(width: 8),
                                        ],
                                        _glassButton(
                                          label: _fill
                                              ? 'Fit entire screen'
                                              : 'Fill viewer',
                                          toggled: _fill,
                                          icon: _fill
                                              ? Icons.fit_screen_rounded
                                              : Icons.fullscreen_rounded,
                                          onTap: _toggleFill,
                                        ),
                                        const SizedBox(width: 8),
                                        _glassButton(
                                          icon: Icons.apps_rounded,
                                          label: 'Open app dock',
                                          onTap: () => showAppSwitcherSheet(
                                              context, engine),
                                        ),
                                        const SizedBox(width: 8),
                                        _glassButton(
                                          icon: Icons.monitor,
                                          label: 'Choose display or desktop',
                                          onTap: _showScreensSheet,
                                        ),
                                        const SizedBox(width: 8),
                                        _qualityMenu(),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          )),
                        ),
                      // --- chrome reveal handle ---------------------------------
                      if (!_chromeVisible)
                        Positioned(
                          top: 4 + _inset.top,
                          left: 0,
                          right: 0,
                          child: Center(
                            child: _control(
                              label: 'Show viewer controls',
                              onTap: () =>
                                  setState(() => _chromeVisible = true),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 22, vertical: 8),
                                child: Container(
                                  width: 44,
                                  height: 5,
                                  decoration: BoxDecoration(
                                    color: Colors.white24,
                                    borderRadius: BorderRadius.circular(3),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      // --- floating bottom controls -----------------------------
                      // Video stays full-bleed (SafeArea bottom:false), but the
                      // CONTROLS must clear the home indicator / rotated-notch
                      // inset or they get clipped in landscape.
                      if (!rail)
                        Positioned(
                          bottom: 12 +
                              MediaQuery.of(context).padding.bottom +
                              _bottomObscured,
                          left: 0,
                          right: 0,
                          child: _chrome(Wrap(
                            alignment: WrapAlignment.center,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              if (!_desktop && panelH == 0) _modePill(),
                              // Phone: the in-app Mac keyboard. Text mode keeps
                              // the hidden field; Actions has fields that work.
                              if (_phoneUi && panelH == 0)
                                _glassButton(
                                  icon: _macKeys
                                      ? Icons.keyboard_hide
                                      : Icons.keyboard,
                                  label: _macKeys
                                      ? 'Hide Mac keyboard'
                                      : 'Show Mac keyboard',
                                  toggled: _macKeys,
                                  onTap: _toggleMacKeys,
                                ),
                              if (_phoneUi && portrait && !_padOn)
                                _glassButton(
                                  icon: Icons.touch_app_rounded,
                                  label: 'Show trackpad',
                                  onTap: () => setState(() => _padOn = true),
                                ),
                              if (!_desktop && !_phoneUi && !TextMode.on ||
                                  !_desktop && TextMode.on)
                                _keyboardButton(),
                              _glassChip(
                                label: 'Actions',
                                onTap: () {
                                  _hideKeyboard();
                                  showViewerActions(context, engine);
                                },
                              ),
                            ],
                          )),
                        ),
                    ],
                  );
                }),
              ),
              if (panelH > 0)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: _macPanel(context, panelH),
                ),
              if (landscapeKeys)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: Padding(
                    padding: EdgeInsets.only(
                        bottom: MediaQuery.paddingOf(context).bottom),
                    child: SizedBox(
                        height: landscapeKeysH,
                        child: ColoredBox(
                          color: const Color(0xFF0B0B0C),
                          child: Column(children: [
                            _appStrip(context),
                            Expanded(child: _macKeyboard()),
                          ]),
                        )),
                  ),
                ),
              if (_listening)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: (panelH > 0 ? panelH : _bottomObscured) + 12,
                  child: _dictationCaption(),
                ),
              if (_keyboardVisible)
                Positioned(
                  left: 0,
                  right: 0,
                  // Sits on top of the soft keyboard; when the keyboard is
                  // down, clear the home indicator instead.
                  bottom: kbInset,
                  child: Padding(
                    padding: EdgeInsets.only(
                        bottom: kbInset > 0
                            ? 0
                            : MediaQuery.of(context).padding.bottom),
                    child: _keyboardBar(),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// First frame not here yet. Counts as "loading" until the renderer has a
  /// real size — `hasVideo` alone only means the track was negotiated, and
  /// showing the raw element then is the grey box.
  bool get _hasPicture =>
      engine.still != null ||
      (engine.hasVideo && engine.pictureSize.width > 0 && _framesFlowing);

  /// Frames decoded since this view opened (or since the picture was last
  /// lost) — polled from WebRTC stats until the first one lands.
  bool _framesFlowing = false;
  int? _framesBaseline;
  Timer? _framePoll;

  // --- freeze watchdog --------------------------------------------------------
  Timer? _freezeTick;
  int _lastFrames = -1, _lastBytes = -1;
  DateTime _lastFrameAt = DateTime.now();
  DateTime _bytesNoFramesSince = DateTime.now();

  /// While the picture is up: if the user acted (touch, swipe, display
  /// switch) and no new frame decodes within 2.5s, or video bytes keep
  /// arriving without decoding, restart the host capture for a keyframe.
  void _startFreezeWatch() {
    _freezeTick?.cancel();
    _freezeTick = Timer.periodic(const Duration(seconds: 1), (_) async {
      if (!mounted || !_framesFlowing) return;
      final c = await engine.videoCounters();
      if (c == null) return;
      final (frames, bytes) = c;
      final now = DateTime.now();
      if (frames > _lastFrames) {
        _lastFrameAt = now;
        _bytesNoFramesSince = now;
      } else if (bytes <= _lastBytes) {
        _bytesNoFramesSince = now; // nothing arriving: just a still screen
      }
      _lastFrames = frames;
      _lastBytes = bytes;
      final acted = engine.lastInteraction;
      final stuckAfterAction = acted.isAfter(_lastFrameAt) &&
          now.difference(acted) > const Duration(milliseconds: 2500) &&
          now.difference(acted) < const Duration(seconds: 15);
      final stuckDecoder =
          now.difference(_bytesNoFramesSince) > const Duration(seconds: 2);
      if (stuckAfterAction || stuckDecoder) {
        if (engine.kickScreen(
            stuckDecoder ? 'decoder stalled' : 'no frame after input')) {
          _bytesNoFramesSince = now;
          _lastFrameAt = now;
        }
      }
    });
  }

  void _watchFrames() {
    _framesFlowing = false;
    _framesBaseline = null;
    _framePoll?.cancel();
    _framePoll = Timer.periodic(const Duration(milliseconds: 400), (t) async {
      final n = await engine.framesDecoded();
      if (!mounted) {
        t.cancel();
        return;
      }
      if (n == null) return;
      _framesBaseline ??= n;
      if (n > _framesBaseline!) {
        t.cancel();
        _framePoll = null;
        setState(() {
          _framesFlowing = true;
          _slow = false;
          _waitTick?.cancel();
          _waitTick = null;
        });
      }
    });
  }

  DateTime _waitingSince = DateTime.now();
  Timer? _waitTick;
  bool _slow = false;

  void _onRenderer() {
    if (!mounted) return;
    setState(() {
      if (_hasPicture) {
        _slow = false;
        _waitTick?.cancel();
        _waitTick = null;
      }
    });
  }

  void _armSlowTimer() {
    _waitTick?.cancel();
    _waitingSince = DateTime.now();
    _slow = false;
    _waitTick = Timer(const Duration(seconds: 6), () {
      if (mounted && !_hasPicture) setState(() => _slow = true);
    });
  }

  /// Kick the host's capture again (stop + start) — recovers a capture that
  /// came up without delivering frames.
  void _retryPicture() {
    HapticFeedback.lightImpact();
    engine.setScreenView(false);
    Future<void>.delayed(const Duration(milliseconds: 250), () {
      if (mounted) engine.setScreenView(true);
    });
    setState(() {
      _armSlowTimer();
      _watchFrames();
    });
  }

  Widget _waiting() {
    final live = engine.phase == RemotePhase.connected;
    final secs = DateTime.now().difference(_waitingSince).inSeconds;
    return Container(
      color: Colors.black,
      alignment: Alignment.center,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(
            width: 26,
            height: 26,
            child: CircularProgressIndicator(
                strokeWidth: 2, color: Colors.white70),
          ),
          const SizedBox(height: 18),
          Text(
            !live
                ? 'RECONNECTING…'
                : (_slow ? 'NO PICTURE YET' : 'CONNECTING TO YOUR SCREEN'),
            style: const TextStyle(
                color: Colors.white70,
                fontSize: 12,
                letterSpacing: 2.6,
                fontWeight: FontWeight.w600),
          ),
          if (_slow && live) ...[
            const SizedBox(height: 8),
            Text('Waiting ${secs}s — the computer may be busy.',
                style: const TextStyle(color: Colors.white38, fontSize: 12)),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _retryPicture,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('RETRY'),
            ),
          ],
        ],
      ),
    );
  }

  // --- controls --------------------------------------------------------------

  /// Fade + disable wrapper for floating controls.
  Widget _chrome(Widget child) => IgnorePointer(
        ignoring: !_chromeVisible,
        child: AnimatedOpacity(
          opacity: _chromeVisible ? 1 : 0,
          duration: const Duration(milliseconds: 180),
          child: child,
        ),
      );

  Widget _glass({required Widget child}) => LiquidGlass(
        radius: 24,
        blur: 20,
        child: child,
      );

  Widget _control(
          {required String label,
          required VoidCallback onTap,
          required Widget child,
          bool? toggled,
          bool? selected}) =>
      Semantics(
        label: label,
        button: true,
        toggled: toggled,
        selected: selected,
        onTap: onTap,
        excludeSemantics: true,
        child: Tooltip(
          message: label,
          excludeFromSemantics: true,
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                child: child,
              ),
            ),
          ),
        ),
      );

  Widget _glassButton(
          {required IconData icon,
          required String label,
          required VoidCallback onTap,
          bool? toggled}) =>
      _glass(
        child: _control(
          label: label,
          toggled: toggled,
          onTap: onTap,
          child: SizedBox(
              width: 48,
              height: 48,
              child: Icon(icon, size: 20, color: Colors.white)),
        ),
      );

  Widget _glassChip(
          {required String label,
          String? semanticLabel,
          required VoidCallback onTap}) =>
      _glass(
        child: _control(
          label: semanticLabel ?? label,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Text(label,
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w600)),
          ),
        ),
      );

  /// Bottom sheet: pick which physical screen to stream, and flip between
  /// virtual desktops (macOS Spaces / Windows desktops) on the host.
  void _showScreensSheet() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) => AnimatedBuilder(
        animation: engine,
        builder: (_, __) {
          final displays = engine.displays;
          final currentId = engine.currentDisplayId;
          final isWindows = engine.hostInfo?['os'] == 'windows';
          return LiquidGlass(
              radius: 26,
              blur: 30,
              child: SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Center(
                        child: Container(
                          width: 36,
                          height: 4,
                          decoration: BoxDecoration(
                            color: Colors.white24,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      _sheetLabel('SCREENS'),
                      const SizedBox(height: 4),
                      if (displays.isEmpty)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 12),
                          child: Text('No screen info from host yet',
                              style: TextStyle(
                                  color: Colors.white38, fontSize: 13)),
                        )
                      else
                        for (final d in displays)
                          ListTile(
                            selected: d['id'] == currentId,
                            minTileHeight: 48,
                            contentPadding: EdgeInsets.zero,
                            dense: true,
                            leading: Icon(
                              (d['primary'] == true)
                                  ? Icons.laptop_mac
                                  : Icons.monitor,
                              color: d['id'] == currentId
                                  ? Colors.white
                                  : Colors.white54,
                              size: 22,
                            ),
                            title: Text(
                              '${d['name'] ?? d['id']}',
                              style: TextStyle(
                                color: d['id'] == currentId
                                    ? Colors.white
                                    : Colors.white70,
                                fontSize: 14,
                                fontWeight: d['id'] == currentId
                                    ? FontWeight.w700
                                    : FontWeight.w400,
                              ),
                            ),
                            trailing: d['id'] == currentId
                                ? const Icon(Icons.check_circle,
                                    color: Colors.greenAccent, size: 20)
                                : null,
                            onTap: () {
                              HapticFeedback.selectionClick();
                              engine.selectDisplay(d['id'] as String);
                            },
                          ),
                      const SizedBox(height: 12),
                      _sheetLabel(isWindows ? 'DESKTOPS' : 'DESKTOPS · SPACES'),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: _desktopButton(
                              icon: Icons.chevron_left,
                              label: 'PREVIOUS',
                              onTap: () => engine.switchDesktop(next: false),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _desktopButton(
                              icon: Icons.grid_view_rounded,
                              label:
                                  isWindows ? 'TASK VIEW' : 'MISSION CONTROL',
                              onTap: engine.missionControl,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _desktopButton(
                              icon: Icons.chevron_right,
                              label: 'NEXT',
                              onTap: () => engine.switchDesktop(next: true),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Text(
                        isWindows
                            ? 'Sends Win+Ctrl+←/→ — switches the active virtual desktop.'
                            : 'Sends ⌃←/⌃→ — switches Spaces on the screen that has keyboard focus.',
                        style: const TextStyle(
                            color: Colors.white38, fontSize: 11),
                      ),
                    ],
                  ),
                ),
              ));
        },
      ),
    );
  }

  Widget _sheetLabel(String text) => Text(
        text,
        style: const TextStyle(
          color: Colors.white54,
          fontSize: 11,
          letterSpacing: 2.5,
          fontWeight: FontWeight.w700,
        ),
      );

  Widget _desktopButton({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) =>
      _control(
        label: switch (label) {
          'PREVIOUS' => 'Previous desktop',
          'NEXT' => 'Next desktop',
          'TASK VIEW' => 'Open task view',
          _ => 'Open Mission Control',
        },
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: LiquidGlass(
          radius: 12,
          blur: 12,
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: Colors.white, size: 20),
              const SizedBox(height: 4),
              Text(
                label,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white70,
                  fontSize: 9,
                  letterSpacing: 1.2,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      );

  Widget _qualityMenu() => _glass(
        child: PopupMenuButton<String>(
          tooltip: 'Screen settings',
          constraints: const BoxConstraints(minWidth: 160),
          icon: const Icon(Icons.tune, size: 20, color: Colors.white),
          color: const Color(0xFF16181D),
          onSelected: engine.setQuality,
          itemBuilder: (_) => const [
            PopupMenuItem(value: 'auto', child: Text('Auto quality')),
            PopupMenuItem(value: 'sharp', child: Text('Sharper text')),
            PopupMenuItem(value: 'smooth', child: Text('Smoother motion')),
            PopupMenuItem(value: 'latency', child: Text('Lowest latency')),
          ],
        ),
      );

  Widget _modePill() {
    Widget seg(_TouchMode m, String label) {
      final selected = _mode == m;
      return _control(
        label: '${label[0]}${label.substring(1).toLowerCase()} mode',
        selected: selected,
        onTap: () {
          setState(() => _mode = m);
          HapticFeedback.selectionClick();
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOut,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          decoration: BoxDecoration(
            color: selected ? Colors.white : Colors.transparent,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: selected ? Colors.black : Colors.white70,
              fontSize: 12,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.2,
            ),
          ),
        ),
      );
    }

    return _glass(
      child: Padding(
        padding: const EdgeInsets.all(3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            seg(_TouchMode.touch, 'TOUCH'),
            seg(_TouchMode.cursor, 'CURSOR'),
            seg(_TouchMode.drag, 'DRAG'),
          ],
        ),
      ),
    );
  }

  // --- keyboard bar ------------------------------------------------------------

  /// Hide the soft keyboard + key bar. (RAISING it never goes through here:
  /// see [_keyboardButton] — the tap must land on the text field itself.)
  void _hideKeyboard() {
    HapticFeedback.lightImpact();
    _keyboardFocus.unfocus();
    SystemChannels.textInput.invokeMethod('TextInput.hide');
    setState(() => _keyboardVisible = false);
  }

  /// The invisible capture field that receives typing. It sits ON TOP of
  /// whatever "open keyboard" control the user taps, so the tap itself
  /// focuses a real text input. That is the only thing iOS Safari (and the
  /// PWA) accepts: focus must happen synchronously inside the touch, on an
  /// input that already exists. The old flow (tap → setState → mount field
  /// in the bar → focus next frame) was outside the gesture, so iOS showed
  /// the bar but never the keyboard.
  ///
  /// [enabled] false = let taps fall through (keyboard already up).
  Widget _captureField({required bool enabled}) => ExcludeSemantics(
        child: IgnorePointer(
          ignoring: !enabled,
          child: Opacity(
            // Not 0: some WebKit builds refuse to focus fully transparent
            // inputs. Visually indistinguishable.
            opacity: 0.011,
            child: TextField(
              controller: _textController,
              focusNode: _keyboardFocus,
              autocorrect: false,
              enableSuggestions: false,
              enableInteractiveSelection: false,
              showCursor: false,
              keyboardType: TextInputType.visiblePassword,
              // >= 16px or iOS Safari zooms the whole page on focus.
              style: const TextStyle(fontSize: 16, color: Colors.transparent),
              decoration: const InputDecoration(
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                filled: false,
                isCollapsed: true,
                contentPadding: EdgeInsets.zero,
              ),
              onChanged: _onTyped,
              onSubmitted: (_) {
                _sendKey(PortableKey.enter);
                _keyboardFocus.requestFocus();
              },
            ),
          ),
        ),
      );

  /// Bottom-bar keyboard toggle. Keyboard down: the capture field covers the
  /// button, so the tap raises the keyboard natively. Keyboard up: the field
  /// lets taps through and the button hides everything.
  Widget _keyboardButton() {
    final up = _keyboardFocus.hasFocus;
    return SizedBox(
      width: 48,
      height: 48,
      child: Stack(
        fit: StackFit.expand,
        children: [
          _glassButton(
            icon: up ? Icons.keyboard_hide : Icons.keyboard,
            label: up ? 'Hide keyboard' : 'Show keyboard',
            toggled: up,
            onTap: up
                ? _hideKeyboard
                : () => _keyboardFocus.requestFocus(), // non-web fallback
          ),
          Positioned.fill(child: _captureField(enabled: !up)),
        ],
      ),
    );
  }

  /// Paste: read the phone clipboard and TYPE it into the focused app on the
  /// Mac (InputMsg.text), so it lands at the cursor immediately — no Cmd+V,
  /// no dependence on syncing the Mac's clipboard. Also mirrors it to the
  /// Mac clipboard so a manual paste still works.
  Future<void> _pasteFromClipboard() async {
    HapticFeedback.lightImpact();
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text;
    if (text == null || text.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            duration: Duration(seconds: 2),
            content: Text('Clipboard is empty — copy something first')));
      }
      return;
    }
    engine.sendInput(InputMsg.text(text)); // typed at the cursor
    engine.pushClipboard(); // keep Mac clipboard in sync too
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          duration: const Duration(seconds: 1),
          content: Text('Pasted ${text.length} chars')));
    }
  }

  Widget _keyboardBar() {
    Widget modChip(String name, String label) {
      final active =
          name == 'shift' ? _shiftLatched : _activeModifiers.contains(name);
      return _control(
        label: switch (name) {
          'meta' => 'Command modifier',
          'ctrl' => 'Control modifier',
          'alt' => 'Alt modifier',
          _ => 'Shift modifier',
        },
        toggled: active,
        onTap: () {
          setState(() {
            if (name == 'shift') {
              _shiftLatched = !_shiftLatched;
            } else if (!_activeModifiers.add(name)) {
              _activeModifiers.remove(name);
            }
          });
          HapticFeedback.selectionClick();
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          margin: const EdgeInsets.only(right: 8),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          decoration: BoxDecoration(
            color: active ? Colors.white : const Color(0xFF23262E),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(label,
              style: TextStyle(
                  color: active ? Colors.black : Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w600)),
        ),
      );
    }

    Widget keyChip(String key, String label, {IconData? icon}) => _control(
          label: 'Send $key',
          onTap: () {
            _sendKey(key);
            HapticFeedback.lightImpact();
          },
          child: Container(
            margin: const EdgeInsets.only(right: 8),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
            decoration: BoxDecoration(
              color: const Color(0xFF23262E),
              borderRadius: BorderRadius.circular(10),
            ),
            child: icon != null
                ? Icon(icon, size: 16, color: Colors.white)
                : Text(label,
                    style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                        fontWeight: FontWeight.w600)),
          ),
        );

    return Container(
      color: const Color(0xFF101318),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  // Re-raise the keyboard after iOS dismissed it. Same trick
                  // as the bottom button: the tap lands on the capture field
                  // only while the keyboard is down.
                  if (!_keyboardFocus.hasFocus)
                    _control(
                      label: 'Show keyboard',
                      onTap: () => _keyboardFocus.requestFocus(),
                      child: Container(
                        margin: const EdgeInsets.only(right: 8),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 9),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.keyboard,
                                  size: 16, color: Colors.black),
                              SizedBox(width: 6),
                              Text('TYPE',
                                  style: TextStyle(
                                      color: Colors.black,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700)),
                            ]),
                      ),
                    ),
                  if (!_keyboardFocus.hasFocus)
                    _control(
                      label: 'Hide keyboard bar',
                      onTap: _hideKeyboard,
                      child: Container(
                        margin: const EdgeInsets.only(right: 8),
                        padding: const EdgeInsets.all(9),
                        decoration: BoxDecoration(
                          color: const Color(0xFF23262E),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(Icons.close_rounded,
                            size: 16, color: Colors.white),
                      ),
                    ),
                  keyChip(PortableKey.escape, 'ESC'),
                  keyChip(PortableKey.tab, 'TAB'),
                  keyChip(PortableKey.enter, 'RET'),
                  modChip('ctrl', 'CTRL'),
                  modChip('alt', 'OPT'),
                  modChip('meta', 'CMD'),
                  modChip('shift', 'SHIFT'),
                  keyChip(PortableKey.up, '', icon: Icons.arrow_upward),
                  keyChip(PortableKey.down, '', icon: Icons.arrow_downward),
                  keyChip(PortableKey.left, '', icon: Icons.arrow_back),
                  keyChip(PortableKey.right, '', icon: Icons.arrow_forward),
                  // Paste = read phone clipboard, TYPE it into the Mac at the
                  // cursor (works even when the Mac clipboard isn't synced).
                  _control(
                    label: 'Paste clipboard text',
                    onTap: _pasteFromClipboard,
                    child: Container(
                      margin: const EdgeInsets.only(right: 8),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 9),
                      decoration: BoxDecoration(
                        color: const Color(0xFF23262E),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child:
                          const Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(Icons.content_paste_go,
                            size: 16, color: Colors.white),
                        SizedBox(width: 6),
                        Text('PASTE',
                            style: TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                                fontWeight: FontWeight.w700)),
                      ]),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
