import 'dart:convert';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../core/auth.dart';
import '../host/host_engine.dart';
import 'agent_core.dart';
import 'parallax.dart';

/// Immersive first-run experience (spec §5): a story told in space, ending in
/// role-specific guided setup. One continuous 3D-feel scene — the starfield
/// and agent core persist across beats while cards and props transition.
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
    with SingleTickerProviderStateMixin {
  late final ParallaxController _parallax;
  late final Ticker _ticker;
  late final AnimationController _pulse;
  final _page = PageController();
  int _beat = 0;
  bool _reduced = false;

  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(
        vsync: this, duration: const Duration(seconds: 3));
    _parallax = ParallaxController(enabled: true);
    _ticker = createTicker((_) => _parallax.tick())..start();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _reduced = MediaQuery.of(context).disableAnimations;
      if (!_reduced) {
        _pulse.repeat();
      } else {
        _ticker.stop(); // parallax freezes at center under reduced motion
      }
      setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker.dispose();
    _pulse.dispose();
    _parallax.dispose();
    _page.dispose();
    super.dispose();
  }

  void _next() {
    if (_beat >= _beats.length - 1) {
      widget.onDone();
      return;
    }
    _page.nextPage(
      duration: _reduced
          ? const Duration(milliseconds: 1)
          : const Duration(milliseconds: 550),
      curve: Curves.easeOutCubic,
    );
  }

  List<_Beat> get _beats => [
        _Beat(
          title: 'Your AI agent never sleeps.',
          body:
              'Claude Code keeps building while you cook, commute, and live your life.',
          scene: (i) => AgentCore(intensity: i, reducedMotion: _reduced),
        ),
        _Beat(
          title: 'But you had to be at your desk.',
          body:
              'Approvals, questions, wrong turns — everything waited until you came back.',
          scene: (i) => Opacity(
            opacity: 0.55,
            child: AgentCore(intensity: i * 0.5, reducedMotion: _reduced),
          ),
        ),
        _Beat(
          title: 'Stay tethered from anywhere.',
          body:
              'Your phone connects straight to your computer. Watch, approve, steer — live.',
          scene: (i) => AnimatedBuilder(
            animation: _pulse,
            builder: (_, __) => TetherThread(
                progress: _reduced ? 0.5 : _pulse.value, encrypted: false),
          ),
        ),
        _Beat(
          title: 'Private by construction.',
          body:
              'End-to-end encrypted, peer-to-peer. Our server only introduces your devices — then steps aside. It can never see your screen.',
          scene: (i) => AnimatedBuilder(
            animation: _pulse,
            builder: (_, __) => TetherThread(
                progress: _reduced ? 0.5 : _pulse.value, encrypted: true),
          ),
        ),
        if (widget.isHost) ..._hostSetupBeats else ..._remoteSetupBeats,
        _Beat(
          title: widget.isHost ? 'You\'re on the grid.' : 'You\'re tethered.',
          body: widget.isHost
              ? 'Leave this running. Your agents are now reachable from your pocket.'
              : 'Your agents are one glance away.',
          scene: (i) => AgentCore(intensity: 1, reducedMotion: _reduced),
          cta: 'Enter Tether',
        ),
      ];

  List<_Beat> get _hostSetupBeats => [
        _Beat(
          title: 'Give it eyes and hands.',
          body:
              'macOS asks for Screen Recording (to stream your screen) and Accessibility (to move the mouse for you). Grant both in System Settings → Privacy & Security when prompted.',
          scene: (i) =>
              const Icon(Icons.visibility_outlined, size: 96, color: Colors.white70),
        ),
        _Beat(
          title: 'One password to rule the door.',
          body:
              'Set a master password. It is verified phone-to-computer with argon2 — never stored on, or sent to, any server.',
          scene: (i) =>
              const Icon(Icons.key_outlined, size: 96, color: Colors.white70),
          builder: (context, next) => _MasterPasswordSetup(
              engine: widget.hostEngine, onDone: next),
        ),
        _Beat(
          title: 'This is your address.',
          body: 'Enter this ID in the Tether app on your phone.',
          scene: (i) => const SizedBox.shrink(),
          builder: (context, next) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SelectableText(
                widget.hostEngine?.identity.deviceId ?? 'THR-????-????',
                style: const TextStyle(
                    fontFamily: 'monospace', fontSize: 32, letterSpacing: 3),
              ),
              const SizedBox(height: 24),
              FilledButton(onPressed: next, child: const Text('Continue')),
            ],
          ),
        ),
      ];

  List<_Beat> get _remoteSetupBeats => [
        _Beat(
          title: 'Pair with your computer.',
          body:
              'Install Tether on your Mac or PC, then type its device ID on the next screen. The first connection needs a one-tap approval on the computer.',
          scene: (i) =>
              const Icon(Icons.phonelink_ring, size: 96, color: Colors.white70),
        ),
      ];

  @override
  Widget build(BuildContext context) {
    final beats = _beats;
    return Scaffold(
      body: MouseRegion(
        onHover: (e) =>
            _parallax.pointer(e.localPosition, MediaQuery.of(context).size),
        child: Stack(
          fit: StackFit.expand,
          children: [
            Starfield(controller: _parallax),
            SafeArea(
              child: Column(
                children: [
                  Expanded(
                    child: PageView.builder(
                      controller: _page,
                      physics: const ClampingScrollPhysics(),
                      onPageChanged: (i) => setState(() => _beat = i),
                      itemCount: beats.length,
                      itemBuilder: (context, i) =>
                          _BeatView(
                            beat: beats[i],
                            parallax: _parallax,
                            onNext: _next,
                            reduced: _reduced,
                          ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(bottom: 24),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        for (var i = 0; i < beats.length; i++)
                          AnimatedContainer(
                            duration: const Duration(milliseconds: 250),
                            margin: const EdgeInsets.symmetric(horizontal: 3),
                            width: i == _beat ? 22 : 6,
                            height: 6,
                            decoration: BoxDecoration(
                              color: i == _beat
                                  ? const Color(0xFF6C8CFF)
                                  : Colors.white24,
                              borderRadius: BorderRadius.circular(3),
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
                      const Text('Skip', style: TextStyle(color: Colors.white38)),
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
    required this.title,
    required this.body,
    required this.scene,
    this.builder,
    this.cta,
  });

  final String title;
  final String body;
  final Widget Function(double intensity) scene;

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
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              ParallaxLayer(
                controller: parallax,
                depth: 0.5,
                child: SizedBox(height: 240, child: Center(child: beat.scene(1))),
              ),
              const SizedBox(height: 24),
              // Glass card hovering above the scene.
              ParallaxLayer(
                controller: parallax,
                depth: 0.15,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(20),
                  child: BackdropFilter(
                    filter: reduced
                        ? ImageFilter.blur()
                        : ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                    child: Container(
                      padding: const EdgeInsets.all(24),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.06),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                            color: Colors.white.withValues(alpha: 0.12)),
                      ),
                      child: Column(
                        children: [
                          Text(beat.title,
                              textAlign: TextAlign.center,
                              style: Theme.of(context)
                                  .textTheme
                                  .headlineSmall
                                  ?.copyWith(fontWeight: FontWeight.w600)),
                          const SizedBox(height: 12),
                          Text(beat.body,
                              textAlign: TextAlign.center,
                              style: Theme.of(context)
                                  .textTheme
                                  .bodyMedium
                                  ?.copyWith(color: Colors.white70)),
                          const SizedBox(height: 20),
                          if (beat.builder != null)
                            beat.builder!(context, onNext)
                          else
                            FilledButton(
                              onPressed: onNext,
                              child: Text(beat.cta ?? 'Next'),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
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
      mainAxisSize: MainAxisSize.min,
      children: [
        TextField(
          controller: _controller,
          obscureText: true,
          decoration: InputDecoration(
            labelText: alreadySet ? 'Change master password (optional)' : 'Master password',
            helperText: 'At least 8 characters',
            border: const OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 16),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (alreadySet)
              TextButton(onPressed: widget.onDone, child: const Text('Keep current')),
            const SizedBox(width: 8),
            FilledButton(
              onPressed: _saving ? null : _save,
              child: Text(_saving ? 'Saving…' : 'Save & continue'),
            ),
          ],
        ),
      ],
    );
  }
}
