import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';

class OmiAvatar extends StatelessWidget {
  const OmiAvatar({super.key, required this.height});

  final double height;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: height * 1.2,
        height: height,
        child: ClipRect(
            child: FittedBox(
          fit: BoxFit.cover,
          child: SvgPicture.asset('assets/omi_avatar.svg',
              width: 340, height: 145, excludeFromSemantics: true),
        )),
      );
}

class OmiTypingAvatar extends StatefulWidget {
  const OmiTypingAvatar({super.key, required this.height});
  final double height;

  @override
  State<OmiTypingAvatar> createState() => _OmiTypingAvatarState();
}

class _OmiTypingAvatarState extends State<OmiTypingAvatar>
    with SingleTickerProviderStateMixin {
  late final _animation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1680),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _animation.reset();
    } else if (!_animation.isAnimating) {
      _animation.repeat();
    }
  }

  @override
  void dispose() {
    _animation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final width = widget.height * 1.2;
    return SizedBox(
      width: width,
      height: widget.height,
      child: ClipRect(
          child: AnimatedBuilder(
        animation: _animation,
        child: Image.asset('assets/omi_typing_spritesheet.png',
            width: width * 4,
            height: widget.height * 3,
            excludeFromSemantics: true),
        builder: (context, sheet) {
          final frame = (_animation.value * 12).floor().clamp(0, 11);
          return OverflowBox(
            alignment: Alignment(-1 + 2 * (frame % 4) / 3, (frame ~/ 4) - 1.0),
            minWidth: width * 4,
            maxWidth: width * 4,
            minHeight: widget.height * 3,
            maxHeight: widget.height * 3,
            child: sheet,
          );
        },
      )),
    );
  }
}
