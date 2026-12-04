import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../theme/cyber.dart';

/// True when the OS asks for reduced motion (prefers-reduced-motion).
bool reduceMotion(BuildContext context) =>
    MediaQuery.maybeDisableAnimationsOf(context) ?? false;

/// Dark panel with a faint accent tint, thin border and bright HUD corner
/// brackets. The fill is opaque so animated backgrounds never sit behind text.
class HudCard extends StatelessWidget {
  const HudCard({
    super.key,
    required this.child,
    this.accent = Cyber.green,
    this.padding = const EdgeInsets.all(18),
    this.glow = false,
  });

  final Widget child;
  final Color accent;
  final EdgeInsetsGeometry padding;
  final bool glow;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      foregroundPainter: _CornerPainter(accent),
      child: Container(
        padding: padding,
        decoration: BoxDecoration(
          color: Color.alphaBlend(accent.withValues(alpha: 0.05), Cyber.panel),
          border: Border.all(color: accent.withValues(alpha: 0.35)),
          boxShadow: glow
              ? [
                  BoxShadow(
                    color: accent.withValues(alpha: 0.22),
                    blurRadius: 28,
                    spreadRadius: 1,
                  ),
                ]
              : null,
        ),
        child: child,
      ),
    );
  }
}

class _CornerPainter extends CustomPainter {
  const _CornerPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const len = 14.0;
    final w = size.width, h = size.height;
    final path = Path()
      ..moveTo(0, len)
      ..lineTo(0, 0)
      ..lineTo(len, 0)
      ..moveTo(w - len, 0)
      ..lineTo(w, 0)
      ..lineTo(w, len)
      ..moveTo(w, h - len)
      ..lineTo(w, h)
      ..lineTo(w - len, h)
      ..moveTo(len, h)
      ..lineTo(0, h)
      ..lineTo(0, h - len);
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..strokeWidth = 2
        ..style = PaintingStyle.stroke,
    );
  }

  @override
  bool shouldRepaint(covariant _CornerPainter oldDelegate) =>
      oldDelegate.color != color;
}

/// Chamfered neon button. Filled (glowing accent, black text) or [ghost]
/// (outline + accent text). A null [onPressed] disables it; [loading] shows a
/// spinner and ignores taps. Keyboard focus draws a cyan ring.
class NeonButton extends StatefulWidget {
  const NeonButton({
    super.key,
    required this.label,
    this.onPressed,
    this.icon,
    this.color = Cyber.green,
    this.ghost = false,
    this.loading = false,
    this.expand = false,
    this.compact = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final Color color;
  final bool ghost;
  final bool loading;

  /// Centre the content across the full width the parent gives it.
  final bool expand;

  /// Smaller padding, for option chips and secondary actions.
  final bool compact;

  @override
  State<NeonButton> createState() => _NeonButtonState();
}

class _NeonButtonState extends State<NeonButton> {
  bool _hover = false;
  bool _focus = false;
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onPressed != null;
    final tappable = enabled && !widget.loading;
    final accent = widget.color;
    final cut = widget.compact ? 6.0 : 10.0;
    final lit = tappable && (_hover || _down);

    final Color fill, fg, edge;
    if (!enabled) {
      // A dim tint of the accent, so a selected option still reads as
      // selected while its whole group is disabled.
      fill = widget.ghost
          ? Colors.transparent
          : Color.alphaBlend(accent.withValues(alpha: 0.16), Cyber.black);
      fg = Cyber.textMuted;
      edge = widget.ghost ? Cyber.dim : accent.withValues(alpha: 0.35);
    } else if (widget.ghost) {
      fill = lit ? accent.withValues(alpha: 0.12) : Colors.transparent;
      fg = accent;
      edge = accent;
    } else {
      fill = accent;
      fg = Cyber.black;
      edge = accent;
    }

    final textTheme = Theme.of(context).textTheme;
    final style =
        (widget.compact ? textTheme.labelMedium : textTheme.labelLarge)?.copyWith(
      color: fg,
      fontWeight: FontWeight.w800,
      letterSpacing: 1.2,
    );

    final Widget content = widget.loading
        ? SizedBox.square(
            dimension: 18,
            child: CircularProgressIndicator(strokeWidth: 2.5, color: fg),
          )
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.icon != null) ...[
                Icon(widget.icon, size: widget.compact ? 16 : 18, color: fg),
                const SizedBox(width: 8),
              ],
              Flexible(
                child: Text(
                  widget.label.toUpperCase(),
                  style: style,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          );

    final button = AnimatedScale(
      scale: _down && tappable ? 0.97 : 1,
      duration: const Duration(milliseconds: 80),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        decoration: ShapeDecoration(
          color: fill,
          shape: Cyber.chamfer(cut, side: BorderSide(color: edge, width: 1.5)),
          shadows: enabled && !widget.ghost
              ? [
                  BoxShadow(
                    color: accent.withValues(alpha: lit ? 0.75 : 0.45),
                    blurRadius: lit ? 28 : 18,
                  ),
                ]
              : const [],
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            customBorder: Cyber.chamfer(cut),
            onTap: tappable ? widget.onPressed : null,
            onHover: (v) => setState(() => _hover = v),
            onFocusChange: (v) => setState(() => _focus = v),
            onHighlightChanged: (v) => setState(() => _down = v),
            splashFactory: NoSplash.splashFactory,
            highlightColor: Colors.transparent,
            hoverColor: Colors.transparent,
            focusColor: Colors.transparent, // the cyan ring shows focus
            child: Padding(
              padding: widget.compact
                  ? const EdgeInsets.symmetric(horizontal: 14, vertical: 10)
                  : const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
              child: widget.expand ? Center(child: content) : content,
            ),
          ),
        ),
      ),
    );

    return Semantics(
      button: true,
      enabled: tappable,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          button,
          if (_focus)
            Positioned(
              left: -5,
              top: -5,
              right: -5,
              bottom: -5,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: ShapeDecoration(
                    shape: Cyber.chamfer(
                      cut + 2,
                      side: const BorderSide(color: Cyber.cyan, width: 2),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Terminal-prompt section heading: "> TITLE ─────".
class SectionLabel extends StatelessWidget {
  const SectionLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.labelLarge?.copyWith(
          color: Cyber.green,
          letterSpacing: 2,
          shadows: Cyber.glow(Cyber.green, blur: 12),
        );
    return Semantics(
      header: true,
      child: Row(
        children: [
          ExcludeSemantics(child: Text('> ', style: style)),
          Text(text.toUpperCase(), style: style),
          const SizedBox(width: 12),
          Expanded(
            child: Container(
              height: 1,
              color: Cyber.green.withValues(alpha: 0.3),
            ),
          ),
        ],
      ),
    );
  }
}

/// Small glowing chamfered tag, e.g. "ADMIN ONLY".
class HudTag extends StatelessWidget {
  const HudTag(this.text, {super.key, this.color = Cyber.magenta});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: ShapeDecoration(
        color: Color.alphaBlend(color.withValues(alpha: 0.12), Cyber.black),
        shape: Cyber.chamfer(6, side: BorderSide(color: color, width: 1.5)),
        shadows: [BoxShadow(color: color.withValues(alpha: 0.35), blurRadius: 12)],
      ),
      child: Text(
        text.toUpperCase(),
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: color,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.5,
            ),
      ),
    );
  }
}

/// Glowing chamfered square holding an icon or a short [label] (initials).
class HudIconBox extends StatelessWidget {
  const HudIconBox({
    super.key,
    this.icon,
    this.label,
    this.color = Cyber.green,
    this.size = 48,
  }) : assert(icon != null || label != null);

  final IconData? icon;
  final String? label;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: ShapeDecoration(
        color: Color.alphaBlend(color.withValues(alpha: 0.12), Cyber.black),
        shape: Cyber.chamfer(size * 0.2,
            side: BorderSide(color: color, width: 1.5)),
        shadows: [BoxShadow(color: color.withValues(alpha: 0.3), blurRadius: 14)],
      ),
      child: icon != null
          ? Icon(icon, size: size * 0.5, color: color)
          : Text(
              label!,
              style: Theme.of(context)
                  .textTheme
                  .titleMedium
                  ?.copyWith(color: color, fontWeight: FontWeight.w800),
            ),
    );
  }
}

/// Message strip for errors, warnings and hints: accent bar on the left,
/// light text on a dark tinted fill (readable whatever the accent).
class HudNotice extends StatelessWidget {
  const HudNotice({
    super.key,
    required this.message,
    this.icon = Icons.error_outline_rounded,
    this.color = Cyber.red,
  });

  final String message;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final soft = BorderSide(color: color.withValues(alpha: 0.4));
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Color.alphaBlend(color.withValues(alpha: 0.1), Cyber.black),
        border: Border(
          left: BorderSide(color: color, width: 3),
          top: soft,
          right: soft,
          bottom: soft,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: Theme.of(context)
                  .textTheme
                  .bodyMedium
                  ?.copyWith(color: Cyber.textBright),
            ),
          ),
        ],
      ),
    );
  }
}

/// Neon text with a magenta/cyan chromatic split that twitches in short
/// bursts (every few seconds, and while hovered). Holds still under reduced
/// motion. Only the main copy is exposed to screen readers.
class GlitchText extends StatefulWidget {
  const GlitchText(this.text, {super.key, this.style, this.color = Cyber.green});

  final String text;
  final TextStyle? style;
  final Color color;

  @override
  State<GlitchText> createState() => _GlitchTextState();
}

class _GlitchTextState extends State<GlitchText>
    with SingleTickerProviderStateMixin {
  static const _rest = Offset(1.5, 0);
  static const _periodMs = 3200;
  static const _burstMs = 300;
  static const _stepMs = 60; // like CSS steps(): jumps, not slides

  late final Ticker _ticker = createTicker(_tick);
  final _rng = math.Random(7);
  Offset _shift = _rest;
  bool _hover = false;
  int _lastStep = -1;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (reduceMotion(context)) {
      _ticker.stop();
      _shift = _rest;
    } else if (!_ticker.isActive) {
      _ticker.start();
    }
  }

  void _tick(Duration elapsed) {
    final ms = elapsed.inMilliseconds;
    final Offset next;
    if (_hover || ms % _periodMs < _burstMs) {
      final step = ms ~/ _stepMs;
      if (step == _lastStep) return;
      _lastStep = step;
      next = Offset(
        (_rng.nextDouble() * 2 - 1) * 4,
        (_rng.nextDouble() * 2 - 1) * 1.5,
      );
    } else {
      next = _rest;
    }
    if (next != _shift) setState(() => _shift = next);
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final base = widget.style ?? DefaultTextStyle.of(context).style;
    Widget ghost(Color color, Offset offset) => ExcludeSemantics(
          child: Transform.translate(
            offset: offset,
            child: Text(widget.text,
                style: base.copyWith(color: color.withValues(alpha: 0.75))),
          ),
        );
    return MouseRegion(
      onEnter: (_) => _hover = true,
      onExit: (_) => _hover = false,
      child: Stack(
        children: [
          ghost(Cyber.magenta, Offset(-_shift.dx, _shift.dy)),
          ghost(Cyber.cyan, Offset(_shift.dx, -_shift.dy)),
          Text(
            widget.text,
            style: base.copyWith(
              color: widget.color,
              shadows: Cyber.glow(widget.color, blur: 40, alpha: 0.5),
            ),
          ),
        ],
      ),
    );
  }
}

/// Terminal block cursor that blinks (steady under reduced motion).
class BlinkingCursor extends StatefulWidget {
  const BlinkingCursor({super.key, this.color = Cyber.green});

  final Color color;

  @override
  State<BlinkingCursor> createState() => _BlinkingCursorState();
}

class _BlinkingCursorState extends State<BlinkingCursor>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1060),
  );
  late final Animation<double> _opacity =
      CurvedAnimation(parent: _controller, curve: const Threshold(0.5));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (reduceMotion(context)) {
      _controller.value = 1;
    } else if (!_controller.isAnimating) {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: FadeTransition(
        opacity: _opacity,
        child: Text('▌', style: TextStyle(color: widget.color)),
      ),
    );
  }
}

/// Yellow/black diagonal warning stripe (fire banner).
class HazardStripe extends StatelessWidget {
  const HazardStripe({super.key, this.height = 8});

  final double height;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      width: double.infinity,
      child: const CustomPaint(painter: _HazardPainter()),
    );
  }
}

class _HazardPainter extends CustomPainter {
  const _HazardPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = Cyber.black);
    final stripe = Paint()..color = Cyber.yellow;
    const step = 16.0;
    final h = size.height;
    for (var x = -h; x < size.width + h; x += step) {
      canvas.drawPath(
        Path()
          ..moveTo(x, h)
          ..lineTo(x + h, 0)
          ..lineTo(x + h + step / 2, 0)
          ..lineTo(x + step / 2, h)
          ..close(),
        stripe,
      );
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
