import 'dart:async';
import 'dart:math';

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

enum _Clip {
  idle('idle', 24, 125),
  blink('idle_blink', 32, 100),
  look('idle_look', 32, 125),
  typing('typing', 12, 140),
  music('music', 24, 100);

  const _Clip(this.asset, this.frames, this.frameMs);
  final String asset;
  final int frames, frameMs;
}

class OmiLiveAvatar extends StatefulWidget {
  const OmiLiveAvatar(
      {super.key,
      required this.height,
      this.typing = false,
      this.playing = false,
      this.active = true});
  final double height;
  final bool typing, playing, active;

  @override
  State<OmiLiveAvatar> createState() => _OmiLiveAvatarState();
}

class _OmiLiveAvatarState extends State<OmiLiveAvatar>
    with WidgetsBindingObserver {
  final _random = Random();
  Timer? _timer;
  _Clip _clip = _Clip.idle;
  int _frame = 0, _blinkIn = 0, _lookIn = 0;
  bool _motionAllowed = false;
  AppLifecycleState? _lifecycle;

  _Clip get _base => widget.typing
      ? _Clip.typing
      : widget.playing
          ? _Clip.music
          : _Clip.idle;
  bool get _running =>
      widget.active &&
      _motionAllowed &&
      (_lifecycle == null || _lifecycle == AppLifecycleState.resumed);
  int _nextBlink() => 8000 + _random.nextInt(7001);
  int _nextLook() => 20000 + _random.nextInt(25001);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _lifecycle = WidgetsBinding.instance.lifecycleState;
    _clip = _base;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final allowed =
        TickerMode.of(context) && !MediaQuery.disableAnimationsOf(context);
    if (allowed != _motionAllowed) {
      _motionAllowed = allowed;
      _restart();
    }
  }

  @override
  void didUpdateWidget(OmiLiveAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.typing != widget.typing ||
        (!widget.typing && oldWidget.playing != widget.playing) ||
        oldWidget.active != widget.active) {
      _restart();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _lifecycle = state;
    setState(_restart);
  }

  void _restart() {
    _blinkIn = _nextBlink();
    _lookIn = _nextLook();
    _play(_base);
  }

  void _play(_Clip clip) {
    _timer?.cancel();
    _clip = clip;
    _frame = 0;
    if (_running) {
      _timer = Timer.periodic(
          Duration(milliseconds: clip.frameMs), (_) => setState(_advance));
    }
  }

  void _advance() {
    if (_base == _Clip.idle) {
      _blinkIn -= _clip.frameMs;
      _lookIn -= _clip.frameMs;
      if (_clip == _Clip.idle && _lookIn <= 0) {
        _lookIn = _nextLook();
        return _play(_Clip.look);
      }
      if (_clip == _Clip.idle && _blinkIn <= 0) {
        _blinkIn = _nextBlink();
        return _play(_Clip.blink);
      }
    }
    _frame = (_frame + 1) % _clip.frames;
    if (_frame == 0 && (_clip == _Clip.look || _clip == _Clip.blink)) {
      _play(_Clip.idle);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // The supplied frames use a 340x145 canvas. Frame (80, 0, 180, 150)
    // at the final logical size so the renderer paints the paths at device resolution.
    final scale = widget.height / 150;
    final path =
        'assets/omi/omi_${_clip.asset}_${(_frame + 1).toString().padLeft(2, '0')}.svg';
    return SizedBox(
      width: 180 * scale,
      height: widget.height,
      child: ClipRect(
          child: OverflowBox(
        alignment: Alignment.topCenter,
        minWidth: 340 * scale,
        maxWidth: 340 * scale,
        minHeight: 145 * scale,
        maxHeight: 145 * scale,
        child: SvgPicture.asset(path,
            width: 340 * scale,
            height: 145 * scale,
            excludeFromSemantics: true),
      )),
    );
  }
}
