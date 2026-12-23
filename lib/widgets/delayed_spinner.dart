import 'dart:async';

import 'package:flutter/material.dart';

/// 잠깐 기다렸다가 나타나는 로딩 표시. 금방 끝나는 건너뛰기에서 스피너가 번쩍이지 않게 한다.
class DelayedSpinner extends StatefulWidget {
  const DelayedSpinner({super.key, this.delay = const Duration(milliseconds: 400)});

  final Duration delay;

  @override
  State<DelayedSpinner> createState() => _DelayedSpinnerState();
}

class _DelayedSpinnerState extends State<DelayedSpinner> {
  bool _shown = false;
  late final Timer _timer = Timer(widget.delay, () => setState(() => _shown = true));

  @override
  void initState() {
    super.initState();
    _timer;
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _shown ? const CircularProgressIndicator(color: Colors.white) : const SizedBox.shrink();
}
