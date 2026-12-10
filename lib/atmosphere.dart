import 'ui_strings.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

class Atmosphere extends StatefulWidget {
  const Atmosphere({super.key, required this.child});
  final Widget child;
  static AtmosphereState? of(BuildContext context) =>
      context.findAncestorStateOfType<AtmosphereState>();

  @override
  State<Atmosphere> createState() => AtmosphereState();
}

class AtmosphereState extends State<Atmosphere> {
  Timer? _snow;
  final _snowVisible = ValueNotifier(false);
  String? _activeSnow;
  Offset? _origin;
  int _burst = 0;
  final _seen = <String, DateTime>{};
  final _surface = GlobalKey();

  void receive(Map message, {Future<Duration?> Function()? trackRemaining}) {
    if (message['role'] != 'assistant' || message['status'] != 'complete') {
      return;
    }
    final cards = message['cards'];
    if (cards is! List) return;
    final now = DateTime.now();
    _seen.removeWhere((_, until) => !until.isAfter(now));
    for (final card in cards.whereType<Map>()) {
      if (card['type'] != 'atmosphere_snow') continue;
      final id = card['event_id'], expires = card['expires_at'];
      if (id is! String ||
          id.isEmpty ||
          expires is! int ||
          _seen.containsKey(id)) continue;
      final remaining = expires * 1000 - now.millisecondsSinceEpoch;
      if (remaining <= 0 || remaining > 120000) continue;
      final value = card['duration'];
      Duration? duration;
      if (!card.containsKey('duration')) {
        duration = Duration(milliseconds: remaining.clamp(1, 90000));
      } else if (value is int && value > 0 && value <= 99999) {
        duration = Duration(seconds: value);
      } else if (value == 'track') {
        duration = const Duration(seconds: 90);
      } else if (value != null || card['source'] != 'request') {
        continue;
      }
      _seen[id] = now.add(const Duration(minutes: 3));
      if (_activeSnow != null && _snow == null && card['source'] != 'request') {
        continue;
      }
      _snow?.cancel();
      _activeSnow = id;
      _snowVisible.value = true;
      setState(
          () => _snow = duration == null ? null : Timer(duration, stopSnow));
      if (value == 'track' && trackRemaining != null) {
        trackRemaining().then((left) {
          if (!mounted ||
              _activeSnow != id ||
              left == null ||
              left <= Duration.zero) return;
          _snow?.cancel();
          _snow = Timer(left, stopSnow);
        });
      }
    }
  }

  void stopSnow() {
    _snow?.cancel();
    _activeSnow = null;
    _snowVisible.value = false;
    setState(() => _snow = null);
  }

  void burst(Offset global) {
    final box = _surface.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || MediaQuery.disableAnimationsOf(context)) return;
    setState(() {
      _origin = box.globalToLocal(global);
      _burst++;
    });
  }

  @override
  void dispose() {
    _snow?.cancel();
    _snowVisible.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(key: _surface, children: [
        widget.child,
        if (_activeSnow != null)
          Positioned.fill(
              child: IgnorePointer(
                  child: _Particles(
                      still: MediaQuery.disableAnimationsOf(context)))),
        if (_origin != null && !MediaQuery.disableAnimationsOf(context))
          Positioned.fill(
              child: IgnorePointer(
                  child: _Particles(
                      key: ValueKey(_burst),
                      origin: _origin,
                      done: () => setState(() => _origin = null)))),
      ]);
}

class SnowHeader extends StatelessWidget {
  const SnowHeader({super.key});
  @override
  Widget build(BuildContext context) {
    final host = Atmosphere.of(context);
    if (host == null) return const SizedBox.shrink();
    return ValueListenableBuilder<bool>(
      valueListenable: host._snowVisible,
      builder: (_, visible, __) => visible
          ? Material(
              color: Theme.of(context).colorScheme.surfaceContainerHigh,
              child: SizedBox(
                  width: double.infinity,
                  child: Align(
                      alignment: Alignment.centerRight,
                      child: TextButton.icon(
                          onPressed: host.stopSnow,
                          icon: const Icon(Icons.close),
                          label: Text(uiText("Выключить снег"))))))
          : const SizedBox.shrink(),
    );
  }
}

class _Particles extends StatefulWidget {
  const _Particles({super.key, this.origin, this.done, this.still = false});
  final Offset? origin;
  final VoidCallback? done;
  final bool still;
  @override
  State<_Particles> createState() => _ParticlesState();
}

class _ParticlesState extends State<_Particles>
    with SingleTickerProviderStateMixin {
  late final clock = AnimationController(
      vsync: this, duration: Duration(seconds: widget.origin == null ? 12 : 3));
  @override
  void initState() {
    super.initState();
    run();
  }

  void run() {
    if (widget.still) {
      clock.stop();
    } else if (widget.origin == null) {
      clock.repeat();
    } else {
      clock.forward().whenCompleteOrCancel(() {
        if (clock.isCompleted) widget.done?.call();
      });
    }
  }

  @override
  void didUpdateWidget(_Particles oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.still != widget.still) run();
  }

  @override
  void dispose() {
    clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
      child: CustomPaint(
          painter: _Painter(clock, widget.origin,
              Theme.of(context).brightness == Brightness.light)));
}

class _Painter extends CustomPainter {
  _Painter(this.clock, this.origin, this.light) : super(repaint: clock);
  final bool light;
  final Animation<double> clock;
  final Offset? origin;
  static final _crystal = _makeCrystal();
  static Path _makeCrystal() {
    final path = Path();
    for (var ray = 0; ray < 6; ray++) {
      final angle = ray * math.pi / 3;
      final axis = Offset(math.cos(angle), math.sin(angle));
      final cross = Offset(-axis.dy, axis.dx);
      path.moveTo(0, 0);
      path.lineTo(axis.dx * 10, axis.dy * 10);
      for (final joint in [4.5, 7.0]) {
        final base = axis * joint;
        for (final side in [-1, 1]) {
          final tip = base + axis * 2 + cross * (side * 2.2);
          path.moveTo(base.dx, base.dy);
          path.lineTo(tip.dx, tip.dy);
        }
      }
    }
    return path;
  }

  void _snow(Canvas canvas, Size size, double t) {
    final random = math.Random(731);
    final count = (size.width * size.height / 5400).round().clamp(44, 230);
    final white = Paint()..color = const Color(0xeaffffff);
    final shadow = Paint()
      ..color = light ? const Color(0x86535362) : const Color(0x557fb3df)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.7);
    final branch = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    final blurredBranch = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..color = shadow.color
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.8);
    for (var i = 0; i < count; i++) {
      final x = random.nextDouble(),
          y = random.nextDouble(),
          depth = random.nextDouble();
      final phase = 2 * math.pi * (t + x);
      final point = Offset(x * size.width + (4 + 8 * depth) * math.sin(phase),
          ((y + t * (depth > .83 ? 2 : 1)) % 1) * (size.height + 32) - 16);
      if (i % 7 != 0) {
        final radius = .8 + depth * 1.6;
        if (light) {
          canvas.drawCircle(point + const Offset(.4, 1), radius, shadow);
        }
        canvas.drawCircle(point, radius, white);
        continue;
      }
      canvas.save();
      canvas.translate(point.dx, point.dy);
      canvas.scale(.46 + depth * .95);
      canvas.rotate(x * 6 + .45 * math.sin(phase));
      canvas.save();
      canvas.translate(.5, 1.4);
      canvas.drawPath(_crystal, blurredBranch..strokeWidth = 2.3);
      canvas.restore();
      canvas.drawPath(
          _crystal,
          branch
            ..color = white.color
            ..strokeWidth = 1.35);
      canvas.restore();
    }
  }

  static const _paper = [
    Color(0xffdf8a18),
    Color(0xfff3bb48),
    Color(0xffc65323),
    Color(0xffdb4942),
    Color(0xffb18a49),
    Color(0xfff0a724)
  ];
  void _burst(Canvas canvas, Size size, double t, Offset start) {
    final random = math.Random(419);
    final flight = 1 - math.pow(1 - t, 3).toDouble();
    final alpha = (255 * (1 - t * t)).round();
    final paint = Paint();
    for (var i = 0; i < 80; i++) {
      final x = random.nextDouble(),
          y = random.nextDouble(),
          spin = random.nextDouble();
      final point =
          Offset.lerp(start, Offset(x * size.width, y * size.height), flight)! +
              Offset(8 * t * math.sin(10 * t + x * 6),
                  -size.height * (.13 + .15 * y) * math.sin(math.pi * t));
      canvas.save();
      canvas.translate(point.dx, point.dy);
      canvas.rotate(x * 6 + (spin - .5) * 8 * t);
      if (i % 9 == 0) {
        // Four alternating faces give the streamer a twisted, reflective surface.
        canvas.scale(.65 + spin * .65);
        for (var fold = 0; fold < 4; fold++) {
          final top = -20.0 + fold * 10;
          final bend = (fold.isEven ? 1 : -1) * (6 + 2 * math.sin(5 * t + x));
          final ribbon = Path()
            ..moveTo(-2, top)
            ..cubicTo(bend - 2, top + 3, bend - 2, top + 7, -2, top + 10)
            ..lineTo(2, top + 10)
            ..cubicTo(bend + 2, top + 7, bend + 2, top + 3, 2, top)
            ..close();
          final base = _paper[i % _paper.length];
          final face = Color.lerp(
              base,
              fold.isEven ? Colors.white : const Color(0xff683310),
              fold.isEven ? .36 : .32)!;
          canvas.drawPath(ribbon, paint..color = face.withAlpha(alpha));
        }
      } else {
        canvas.scale(.25 + .75 * math.cos(spin * 8 + t * 9).abs(), .7 + y * .6);
        canvas.drawRect(const Rect.fromLTWH(-2, -4, 4, 8),
            paint..color = _paper[i % _paper.length].withAlpha(alpha));
      }
      canvas.restore();
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    final start = origin;
    if (start == null) {
      _snow(canvas, size, clock.value);
    } else {
      _burst(canvas, size, clock.value, start);
    }
  }

  @override
  bool shouldRepaint(_Painter oldDelegate) =>
      oldDelegate.clock != clock ||
      oldDelegate.origin != origin ||
      oldDelegate.light != light;
}

enum PostcardTheme {
  neutral(Color(0xff36566a), Color(0xff859dad)),
  birthday(Color(0xff874169), Color(0xffc47897)),
  newYear(Color(0xffa44218), Color(0xffbd692f));

  const PostcardTheme(this.accent, this.highlight);
  final Color accent, highlight;
  static PostcardTheme fromWire(Object? value) => switch (value) {
        'new_year' => newYear,
        'birthday' => birthday,
        _ => neutral,
      };
}

class GreetingPostcard extends StatefulWidget {
  const GreetingPostcard(
      {super.key, required this.text, this.theme = PostcardTheme.neutral});
  final String text;
  final PostcardTheme theme;
  @override
  State<GreetingPostcard> createState() => _GreetingPostcardState();
}

class _GreetingPostcardState extends State<GreetingPostcard> {
  bool open = false;
  Offset? tap;
  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final ink = dark ? const Color(0xffffe8bf) : const Color(0xff482e1d);
    final words = Column(mainAxisSize: MainAxisSize.min, children: [
      Text(open ? widget.text : uiText("Для вас открытка"),
          textAlign: TextAlign.center,
          style: TextStyle(
              fontFamily: 'serif',
              fontStyle: FontStyle.italic,
              fontSize: open ? 20 : 26,
              height: 1.25,
              color: ink)),
      const SizedBox(height: 14),
      Builder(
          builder: (buttonContext) => Listener(
                onPointerDown: (event) => tap = event.position,
                onPointerCancel: (_) => tap = null,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                      backgroundColor: widget.theme.accent,
                      foregroundColor: Colors.white),
                  icon: Icon(
                      open ? Icons.celebration_outlined : Icons.mail_outline,
                      size: 18),
                  label: Text(open ? uiText("Ещё конфетти") : uiText("Распахнуть")),
                  onPressed: () {
                    setState(() => open = true);
                    final box = buttonContext.findRenderObject() as RenderBox;
                    Atmosphere.of(context)?.burst(
                        tap ?? box.localToGlobal(box.size.center(Offset.zero)));
                    tap = null;
                  },
                ),
              )),
    ]);
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 680),
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: CustomPaint(
            painter: _Stationery(dark, widget.theme),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
              child: LayoutBuilder(builder: (_, size) {
                final wide = size.maxWidth >= 350;
                final envelope = SizedBox(
                    width: wide ? 152 : 116,
                    height: wide ? 138 : 98,
                    child: CustomPaint(painter: _Envelope(open, widget.theme)));
                return wide
                    ? Row(children: [
                        envelope,
                        const SizedBox(width: 14),
                        Expanded(child: words)
                      ])
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [envelope, words]);
              }),
            )),
      ),
    );
  }
}

class _Stationery extends CustomPainter {
  const _Stationery(this.dark, this.theme);
  final PostcardTheme theme;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final area = Offset.zero & size;
    final paint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: dark
            ? const [Color(0xff40352e), Color(0xff302924)]
            : const [Color(0xfffff7e7), Color(0xfff0d8b8)],
      ).createShader(area);
    canvas.drawRect(area, paint);
    paint.shader = null;
    final grain = math.Random(408);
    paint.color = dark ? Colors.white10 : const Color(0x196a4524);
    for (var i = 0; i < 350; i++) {
      final point = Offset(
          grain.nextDouble() * size.width, grain.nextDouble() * size.height);
      canvas.drawLine(point, point + const Offset(1.3, -.4), paint);
    }
    final stamps = [theme.accent, const Color(0xffcbab72), theme.highlight];
    for (final y in [0.0, size.height - 4]) {
      for (var i = 0; i * 21 < size.width + 20; i++) {
        final x = i * 21.0 - 8;
        final stripe = Path()
          ..moveTo(x, y + 4)
          ..lineTo(x + 5, y)
          ..lineTo(x + 16, y)
          ..lineTo(x + 11, y + 4)
          ..close();
        canvas.drawPath(stripe, paint..color = stamps[i % 3]);
      }
    }
  }

  @override
  bool shouldRepaint(_Stationery oldDelegate) =>
      oldDelegate.dark != dark || oldDelegate.theme != theme;
}

class _Envelope extends CustomPainter {
  const _Envelope(this.open, this.theme);
  final PostcardTheme theme;
  final bool open;

  @override
  void paint(Canvas c, Size size) {
    c.save();
    final scale = math.min(size.width / 160, size.height / 140);
    c.translate(
        (size.width - 160 * scale) / 2, (size.height - 140 * scale) / 2);
    c.scale(scale);
    final p = Paint()..strokeCap = StrokeCap.round;
    void polygon(List<Offset> points, Color color) {
      final path = Path()..addPolygon(points, true);
      c.drawPath(path, p..color = color);
    }

    void sprig(Offset base, double angle) {
      c.save();
      c.translate(base.dx, base.dy);
      c.rotate(angle);
      p
        ..color = const Color(0xff49624b)
        ..strokeWidth = 1.6;
      c.drawLine(Offset.zero, const Offset(0, -54), p);
      for (var j = 1; j <= 9; j++) {
        final y = -j * 5.0, spread = 12 - j * .85;
        for (final sign in [-1, 1]) {
          c.drawLine(Offset(0, y), Offset(sign * spread, y - 11), p);
        }
      }
      c.restore();
    }

    if (theme == PostcardTheme.newYear) {
      sprig(const Offset(46, 125), -1);
      sprig(const Offset(113, 119), .78);
      for (final berry in const [
        Offset(132, 110),
        Offset(141, 105),
        Offset(142, 115)
      ]) {
        c.drawCircle(berry, 3.8, p..color = const Color(0xffa3452a));
      }
    }
    c.translate(77, 83);
    c.rotate(-.11);
    final body = RRect.fromRectAndRadius(
        const Rect.fromLTWH(-58, -30, 116, 76), const Radius.circular(4));
    c.drawShadow(Path()..addRRect(body), Colors.black, 4, false);
    c.drawRRect(body, p..color = const Color(0xffc49b71));
    if (open) {
      polygon(const [Offset(-58, -28), Offset(0, -69), Offset(58, -28)],
          const Color(0xffc8a47a));
      c.save();
      c.rotate(-.08);
      c.drawRRect(
          RRect.fromRectAndRadius(
              const Rect.fromLTWH(-41, -59, 82, 73), const Radius.circular(3)),
          p..color = const Color(0xffffedca));
      c.drawRect(
          const Rect.fromLTWH(-37, -55, 74, 63), p..color = theme.accent);
      if (theme == PostcardTheme.newYear) {
        for (final (y, w) in [(-43.0, 7.0), (-35.0, 12.0), (-25.0, 17.0)]) {
          polygon(
              [Offset(-6, y), Offset(-6 - w, y + 17), Offset(-6 + w, y + 17)],
              const Color(0xff294e42));
          polygon([
            Offset(-6, y),
            Offset(-10 - w * .45, y + 10),
            Offset(-5, y + 7),
            Offset(-2, y + 9)
          ], const Color(0xffffeac9));
        }
        c.drawCircle(
            const Offset(21, -43), 3, p..color = const Color(0xffffd783));
      } else if (theme == PostcardTheme.birthday) {
        for (final (x, y, color) in [
          (-20.0, -38.0, const Color(0xffedb547)),
          (1.0, -44.0, const Color(0xff9ccac6)),
          (19.0, -34.0, const Color(0xffed99a4))
        ]) {
          c.drawLine(
              Offset(x, y + 6),
              const Offset(2, -13),
              p
                ..color = Colors.white70
                ..strokeWidth = 1);
          c.drawOval(
              Rect.fromCenter(center: Offset(x, y), width: 15, height: 20),
              p..color = color);
        }
      } else {
        c.drawCircle(
            const Offset(20, -43), 5, p..color = const Color(0xffefcf9c));
        polygon(const [
          Offset(-37, -20),
          Offset(-15, -39),
          Offset(0, -27),
          Offset(13, -35),
          Offset(37, -16),
          Offset(-37, -16)
        ], theme.highlight);
      }
      c.restore();
    }
    polygon(const [
      Offset(-58, -28),
      Offset(0, 8),
      Offset(58, -28),
      Offset(58, 44),
      Offset(-58, 44)
    ], const Color(0xffe6c399));
    polygon(const [Offset(-58, 44), Offset(0, -1), Offset(58, 44)],
        const Color(0xfff2d9b2));
    if (!open) {
      polygon(const [Offset(-58, -29), Offset(58, -29), Offset(0, 14)],
          const Color(0xffffe4bb));
    }
    final seal = Offset(0, open ? 11 : 13);
    c.drawCircle(seal, 13, p..color = theme.accent);
    c.drawCircle(seal, 10, p..color = theme.highlight);
    final star = List.generate(16, (i) {
      final angle = i * math.pi / 8,
          r = i.isEven ? (i % 4 == 0 ? 8.0 : 5.5) : 1.7;
      return seal + Offset(math.sin(angle) * r, math.cos(angle) * r);
    });
    if (theme == PostcardTheme.newYear) {
      polygon(star, const Color(0xffffd396));
    } else if (theme == PostcardTheme.birthday) {
      c.drawOval(
          Rect.fromCenter(
              center: seal - const Offset(0, 2), width: 8, height: 10),
          p..color = const Color(0xffffe6af));
      c.drawLine(seal + const Offset(0, 3), seal + const Offset(-2, 7),
          p..strokeWidth = 1);
    } else {
      polygon([
        seal + const Offset(0, -7),
        seal + const Offset(4, 0),
        seal + const Offset(0, 7),
        seal + const Offset(-4, 0)
      ], const Color(0xfff6e8cd));
    }
    c.restore();
  }

  @override
  bool shouldRepaint(_Envelope oldDelegate) =>
      oldDelegate.open != open || oldDelegate.theme != theme;
}
