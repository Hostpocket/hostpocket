import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../core/auth.dart';
import '../host/host_engine.dart';
import '../features_page.dart';
import '../ui/tether_style.dart';
import 'parallax.dart';
import 'tether_scene.dart';

/// Immersive first-run experience (spec §5) — redesigned to the owner's
/// direction: clean, elegant, typography-led. One continuous scene: a quiet
/// aurora depth backdrop (gyroscope/cursor parallax) with the signature
/// tether mark — computer and phone joined by a living thread — evolving
/// through the story. Big display type carries the narrative; guided setup
/// happens inside the flow.
///
/// Respects reduced motion (MediaQuery.disableAnimations): parallax pins,
/// loops freeze, transitions become simple fades.
class OnboardingFlow extends StatefulWidget {
  const OnboardingFlow({
    super.key,
    required this.isHost,
    required this.onDone,
    this.hostEngine,
  });

  final bool isHost;
  final HostEngine? hostEngine;
  final VoidCallback onDone;

  @override
  State<OnboardingFlow> createState() => _OnboardingFlowState();
}

class _OnboardingFlowState extends State<OnboardingFlow>
    with TickerProviderStateMixin {
  late final ParallaxController _parallax;
  late final Ticker _ticker;
  final _page = PageController();
  int _beat = 0;
  bool _reduced = false;

  @override
  void initState() {
    super.initState();
    _parallax = ParallaxController(enabled: true);
    _ticker = createTicker((_) => _parallax.tick())..start();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _reduced = MediaQuery.of(context).disableAnimations;
      if (_reduced) _ticker.stop();
      setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker.dispose();
    _parallax.dispose();
    _page.dispose();
    super.dispose();
  }

  void _next() {
    if (_beat >= _beats.length - 1) {
      widget.onDone();
      return;
    }
    HapticFeedback.selectionClick();
    _page.nextPage(
      duration: _reduced
          ? const Duration(milliseconds: 1)
          : const Duration(milliseconds: 520),
      curve: Curves.easeOutCubic,
    );
  }

  List<_Beat> get _beats => [
        _Beat(
          eyebrow: 'HOSTPOCKET',
          title: 'YOUR AGENT\nNEVER SLEEPS',
          body:
              'Claude Code keeps building while you cook, commute, and live your life.',
          scene: TetherScene(TetherSceneState.working, animate: !_reduced),
        ),
        _Beat(
          eyebrow: 'THE PROBLEM',
          title: 'BUT YOU HAD\nTO BE THERE',
          body:
              'Approvals, questions, wrong turns — everything waited until you came back to the desk.',
          scene: TetherScene(TetherSceneState.apart, animate: !_reduced),
        ),
        _Beat(
          eyebrow: 'THE PROMISE',
          title: 'STAY TETHERED\nFROM ANYWHERE',
          body:
              'Your phone connects straight to your computer. Watch the terminal, approve, steer — live.',
          scene: TetherScene(TetherSceneState.linked, animate: !_reduced),
        ),
        _Beat(
          eyebrow: 'PRIVACY',
          title: 'PRIVATE BY\nCONSTRUCTION',
          body:
              'End-to-end encrypted between your two devices. Our server introduces them and, if a network blocks direct connections, passes the locked messages along. It can never see your screen.',
          scene: TetherScene(TetherSceneState.sealed, animate: !_reduced),
        ),
        _Beat(
          title: 'WHAT YOU\nCAN DO',
          scene: null,
          builder: (context, next) => FeatureTaster(onNext: next),
        ),
        if (widget.isHost) ..._hostSetupBeats else ..._remoteSetupBeats,
        _Beat(
          eyebrow: 'READY',
          title: widget.isHost ? 'YOU\'RE ON\nTHE GRID' : 'YOU\'RE\nTETHERED',
          body: widget.isHost
              ? 'Leave this running. Your agents are now reachable from your pocket.'
              : 'Your agents are one glance away.',
          scene: TetherScene(TetherSceneState.linked, animate: !_reduced),
          cta: 'ENTER TETHER',
        ),
      ];

  List<_Beat> get _hostSetupBeats => [
        _Beat(
          eyebrow: 'SETUP · 1 OF 3',
          title: 'EYES AND\nHANDS',
          body:
              'macOS will ask for Screen Recording (to stream your screen) and Accessibility (to move the mouse for you). Grant both in System Settings → Privacy & Security when prompted.',
          scene: TetherScene(TetherSceneState.working, animate: !_reduced),
        ),
        _Beat(
          eyebrow: 'SETUP · 2 OF 3',
          title: 'ONE PASSWORD,\nONE DOOR',
          body:
              'Verified phone-to-computer with argon2. Never stored on, or sent to, any server.',
          scene: TetherScene(TetherSceneState.sealed, animate: !_reduced),
          builder: (context, next) =>
              _MasterPasswordSetup(engine: widget.hostEngine, onDone: next),
        ),
        _Beat(
          eyebrow: 'SETUP · 3 OF 3',
          title: 'THIS IS YOUR\nADDRESS',
          body: 'Enter this ID in the Hostpocket app on your phone.',
          scene: TetherScene(TetherSceneState.linked, animate: !_reduced),
          builder: (context, next) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              SelectableText(
                widget.hostEngine?.identity.deviceId ?? 'THR-????-????',
                style: T.mono.copyWith(fontSize: 30, letterSpacing: 4),
              ),
              const SizedBox(height: 22),
              FilledButton(
                  onPressed: next,
                  child: const Text('CONTINUE',
                      style: TextStyle(letterSpacing: 1.5))),
            ],
          ),
        ),
      ];

  List<_Beat> get _remoteSetupBeats => [
        _Beat(
          eyebrow: 'SETUP',
          title: 'PAIR WITH YOUR\nCOMPUTER',
          body:
              'Install Hostpocket on your Mac or PC, then type its ID on the next screen. First connection needs a one-tap approval on the computer — nobody gets in without you.',
          scene: TetherScene(TetherSceneState.linked, animate: !_reduced),
        ),
      ];

  @override
  Widget build(BuildContext context) {
    final beats = _beats;
    return Scaffold(
      backgroundColor: T.bg,
      body: MouseRegion(
        onHover: (e) =>
            _parallax.pointer(e.localPosition, MediaQuery.of(context).size),
        child: Stack(
          fit: StackFit.expand,
          children: [
            AuroraBackdrop(controller: _parallax),
            SafeArea(
              child: Column(
                children: [
                  Expanded(
                    child: PageView.builder(
                      controller: _page,
                      physics: const ClampingScrollPhysics(),
                      onPageChanged: (i) => setState(() => _beat = i),
                      itemCount: beats.length,
                      itemBuilder: (context, i) => _BeatView(
                        beat: beats[i],
                        parallax: _parallax,
                        onNext: _next,
                        reduced: _reduced,
                      ),
                    ),
                  ),
                  // Progress rail.
                  Padding(
                    padding: const EdgeInsets.only(bottom: 26),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        for (var i = 0; i < beats.length; i++)
                          AnimatedContainer(
                            duration: const Duration(milliseconds: 250),
                            margin: const EdgeInsets.symmetric(horizontal: 3),
                            width: i == _beat ? 26 : 6,
                            height: 3,
                            decoration: BoxDecoration(
                              color: i == _beat ? T.ink : T.inkFaint,
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Positioned(
              top: 8,
              right: 8,
              child: SafeArea(
                child: TextButton(
                  onPressed: widget.onDone,
                  child:
                      Text('SKIP', style: T.label.copyWith(color: T.inkFaint)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Beat {
  _Beat({
    this.eyebrow,
    required this.title,
    this.body,
    required this.scene,
    this.builder,
    this.cta,
  });

  final String? eyebrow;
  final String title;
  final String? body;

  /// Null leaves the room to the content.
  final Widget? scene;

  /// Optional interactive setup content replacing the default Next button.
  final Widget Function(BuildContext, VoidCallback next)? builder;
  final String? cta;
}

class _BeatView extends StatelessWidget {
  const _BeatView({
    required this.beat,
    required this.parallax,
    required this.onNext,
    required this.reduced,
  });

  final _Beat beat;
  final ParallaxController parallax;
  final VoidCallback onNext;
  final bool reduced;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, viewport) {
      return SingleChildScrollView(
        // Beats normally fit; scrolling only kicks in when setup widgets
        // (text fields, keyboards) push past the viewport — no 1px overflows.
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: viewport.maxHeight),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(28, 12, 28, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    // Scene floats above the words, deeper in the parallax stack.
                    if (beat.scene != null) ParallaxLayer(
                      controller: parallax,
                      depth: 0.5,
                      child: FloatingScene(
                        animate: !reduced,
                        child: SizedBox(
                            height: 210,
                            width: double.infinity,
                            child: beat.scene),
                      ),
                    ),
                    const SizedBox(height: 30),
                    ParallaxLayer(
                      controller: parallax,
                      depth: 0.12,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (beat.eyebrow != null) ...[
                            Text(beat.eyebrow!, style: T.label),
                            const SizedBox(height: 12),
                          ],
                          Text(beat.title, style: T.display(context, size: 40)),
                          if (beat.body != null) ...[
                            const SizedBox(height: 14),
                            Text(beat.body!, style: T.body),
                          ],
                          const SizedBox(height: 26),
                          if (beat.builder != null)
                            beat.builder!(context, onNext)
                          else
                            FilledButton(
                              onPressed: onNext,
                              child: Text(beat.cta ?? 'NEXT',
                                  style: const TextStyle(letterSpacing: 1.5)),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    });
  }
}

/// Inline master-password setup used inside the host onboarding beat.
class _MasterPasswordSetup extends StatefulWidget {
  const _MasterPasswordSetup({required this.engine, required this.onDone});

  final HostEngine? engine;
  final VoidCallback onDone;

  @override
  State<_MasterPasswordSetup> createState() => _MasterPasswordSetupState();
}

class _MasterPasswordSetupState extends State<_MasterPasswordSetup> {
  final _controller = TextEditingController();
  bool _saving = false;

  Future<void> _save() async {
    final engine = widget.engine;
    if (engine == null || _controller.text.length < 8) return;
    setState(() => _saving = true);
    final salt = MasterPassword.randomBytes(16);
    final key = await MasterPassword.deriveKey(_controller.text, salt);
    await engine.trust.setMasterVerifier(
        saltB64: base64Encode(salt), keyB64: base64Encode(key));
    widget.onDone();
  }

  @override
  Widget build(BuildContext context) {
    final alreadySet = widget.engine?.trust.hasMasterPassword ?? false;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        TextField(
          controller: _controller,
          obscureText: true,
          decoration: InputDecoration(
            labelText: alreadySet
                ? 'Change master password (optional)'
                : 'Master password',
            helperText: 'At least 8 characters',
          ),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            FilledButton(
              onPressed: _saving ? null : _save,
              child: Text(_saving ? 'SAVING…' : 'SAVE & CONTINUE',
                  style: const TextStyle(letterSpacing: 1.2)),
            ),
            const SizedBox(width: 10),
            if (alreadySet)
              TextButton(
                  onPressed: widget.onDone, child: const Text('Keep current')),
          ],
        ),
      ],
    );
  }
}
