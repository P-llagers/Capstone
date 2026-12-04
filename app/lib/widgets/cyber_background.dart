import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../theme/cyber.dart';
import 'hud_widgets.dart' show reduceMotion;

/// Near-black backdrop: faint grid, neon haze in two corners and CRT
/// scanlines. With [rain], columns of hex characters (like RFID UIDs) fall
/// and a scan beam sweeps down (landing screen). Holds still under reduced
/// motion.
class CyberBackground extends StatefulWidget {
  const CyberBackground({super.key, this.rain = true});

  final bool rain;

  @override
  State<CyberBackground> createState() => _CyberBackgroundState();
}

class _RainColumn {
  _RainColumn(this.x, this.speed, this.offset, this.label);

  final double x;
  final double speed; // px per second
  final double offset; // 0..1 start position
  final TextPainter label; // the whole column, one glyph per line
}

class _CyberBackgroundState extends State<CyberBackground>
    with SingleTickerProviderStateMixin {
  static const _glyphs = '0123456789ABCDEF:/<>=+*#';

  // Elapsed seconds, unbounded, so motion never jumps at a loop boundary.
  final _seconds = ValueNotifier<double>(0);
  late final Ticker _ticker =
      createTicker((e) => _seconds.value = e.inMicroseconds / 1e6);

  List<_RainColumn> _columns = const [];
  double _columnsWidth = -1;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!widget.rain || reduceMotion(context)) {
      _ticker.stop();
    } else if (!_ticker.isActive) {
      _ticker.start();
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _seconds.dispose();
    _disposeColumns();
    super.dispose();
  }

  void _disposeColumns() {
    for (final c in _columns) {
      c.label.dispose();
    }
  }

  // Lays the text out once per width; frames only move it.
  void _ensureColumns(double width) {
    if (width == _columnsWidth) return;
    _disposeColumns();
    _columnsWidth = width;
    final rng = math.Random(42);
    final columns = <_RainColumn>[];
    for (var x = 6.0; x < width; x += 22) {
      if (rng.nextDouble() < 0.4) continue; // keep it sparse
      final length = 8 + rng.nextInt(18);
      final spans = <TextSpan>[
        for (var i = 0; i < length; i++)
          TextSpan(
            text: _glyphs[rng.nextInt(_glyphs.length)] +
                (i == length - 1 ? '' : '\n'),
            style: TextStyle(
              // Fades in towards the bright leading glyph at the bottom.
              color: i == length - 1
                  ? const Color(0xFFB8FFB8).withValues(alpha: 0.8)
                  : (rng.nextDouble() < 0.1 ? Cyber.cyan : Cyber.green)
                      .withValues(alpha: 0.05 + 0.35 * i / length),
            ),
          ),
      ];
      columns.add(_RainColumn(
        x,
        30 + rng.nextDouble() * 70,
        rng.nextDouble(),
        TextPainter(
          text: TextSpan(
            style: const TextStyle(
                fontFamily: Cyber.font, fontSize: 14, height: 1.15),
            children: spans,
          ),
          textDirection: TextDirection.ltr,
        )..layout(),
      ));
    }
    _columns = columns;
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        // Static layers get their own RepaintBoundary and are painted once.
        const RepaintBoundary(child: CustomPaint(painter: _BasePainter())),
        if (widget.rain)
          LayoutBuilder(builder: (context, constraints) {
            _ensureColumns(constraints.maxWidth);
            return RepaintBoundary(
              child: CustomPaint(painter: _RainPainter(_seconds, _columns)),
            );
          }),
        const IgnorePointer(
          child: RepaintBoundary(child: CustomPaint(painter: _ScanlinePainter())),
        ),
      ],
    );
  }
}

class _BasePainter extends CustomPainter {
  const _BasePainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = Cyber.black);

    void haze(Offset centre, double radius, Color color) {
      final rect = Rect.fromCircle(center: centre, radius: radius);
      canvas.drawRect(
        rect,
        Paint()
          ..shader = RadialGradient(colors: [
            color.withValues(alpha: 0.10),
            color.withValues(alpha: 0),
          ]).createShader(rect),
      );
    }

    final r = size.shortestSide;
    haze(Offset(0, size.height), r * 0.9, Cyber.magenta);
    haze(Offset(size.width, 0), r * 0.8, Cyber.cyan);

    final grid = Paint()
      ..color = Cyber.green.withValues(alpha: 0.045)
      ..strokeWidth = 1;
    const gap = 40.0;
    for (var x = 0.0; x < size.width; x += gap) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), grid);
    }
    for (var y = 0.0; y < size.height; y += gap) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// CRT scanlines: 2 px tinted line every 4 px (the brief's gradient).
class _ScanlinePainter extends CustomPainter {
  const _ScanlinePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final line = Paint()..color = Cyber.green.withValues(alpha: 0.035);
    for (var y = 2.0; y < size.height; y += 4) {
      canvas.drawRect(Rect.fromLTWH(0, y, size.width, 2), line);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _RainPainter extends CustomPainter {
  _RainPainter(this.seconds, this.columns) : super(repaint: seconds);

  final ValueNotifier<double> seconds;
  final List<_RainColumn> columns;

  @override
  void paint(Canvas canvas, Size size) {
    final t = seconds.value;
    for (final c in columns) {
      final h = c.label.height;
      final travel = size.height + h;
      final y = (t * c.speed + c.offset * travel) % travel - h;
      c.label.paint(canvas, Offset(c.x, y));
    }

    // A soft green beam sweeping down every 7 s.
    const beam = 140.0;
    final by = (t % 7) / 7 * (size.height + beam) - beam;
    final rect = Rect.fromLTWH(0, by, size.width, beam);
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Cyber.green.withValues(alpha: 0),
            Cyber.green.withValues(alpha: 0.07),
            Cyber.green.withValues(alpha: 0),
          ],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(covariant _RainPainter oldDelegate) =>
      oldDelegate.columns != columns;
}

/// HUD status strip with text that scrolls sideways forever (decorative).
class HudTicker extends StatefulWidget {
  const HudTicker({
    super.key,
    required this.text,
    this.color = Cyber.cyan,
    this.speed = 36,
  });

  final String text;
  final Color color;

  /// Logical pixels per second.
  final double speed;

  @override
  State<HudTicker> createState() => _HudTickerState();
}

class _HudTickerState extends State<HudTicker>
    with SingleTickerProviderStateMixin {
  final _seconds = ValueNotifier<double>(0);
  late final Ticker _ticker =
      createTicker((e) => _seconds.value = e.inMicroseconds / 1e6);
  TextPainter? _label;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _label?.dispose();
    _label = TextPainter(
      text: TextSpan(
        text: widget.text,
        style: Theme.of(context).textTheme.labelLarge?.copyWith(
              color: widget.color,
              fontWeight: FontWeight.w700,
              letterSpacing: 2,
            ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    if (reduceMotion(context)) {
      _ticker.stop();
    } else if (!_ticker.isActive) {
      _ticker.start();
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _seconds.dispose();
    _label?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: Container(
        height: 34,
        decoration: BoxDecoration(
          color: const Color(0xE6080A08),
          border: Border.symmetric(
            horizontal:
                BorderSide(color: widget.color.withValues(alpha: 0.6)),
          ),
        ),
        child: ClipRect(
          child: CustomPaint(
            painter: _TickerPainter(_seconds, _label!, widget.speed),
            size: Size.infinite,
          ),
        ),
      ),
    );
  }
}

class _TickerPainter extends CustomPainter {
  _TickerPainter(this.seconds, this.label, this.speed)
      : super(repaint: seconds);

  final ValueNotifier<double> seconds;
  final TextPainter label;
  final double speed;

  @override
  void paint(Canvas canvas, Size size) {
    final width = label.width;
    if (width <= 0) return;
    final shift = (seconds.value * speed) % width;
    final y = (size.height - label.height) / 2;
    for (var x = -shift; x < size.width; x += width) {
      label.paint(canvas, Offset(x, y));
    }
  }

  @override
  bool shouldRepaint(covariant _TickerPainter oldDelegate) =>
      oldDelegate.label != label || oldDelegate.speed != speed;
}
