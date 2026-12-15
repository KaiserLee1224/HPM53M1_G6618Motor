import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

import '../../state/app_state.dart';
import '../../theme/gui_palette.dart';
import '../../theme/gui_type.dart';
import '../../widgets/gui_button.dart';
import '../toast_overlay.dart';
import 'host_overview.dart';
import 'host_widgets.dart';
import 'host_secondary_views.dart';

class HostShell extends StatefulWidget {
  static const String productName = 'Alice Dynamic';

  const HostShell({
    super.key,
    required this.state,
    required this.lightTheme,
    required this.onToggleTheme,
  });

  final AppState state;
  final bool lightTheme;
  final VoidCallback onToggleTheme;

  @override
  State<HostShell> createState() => _HostShellState();
}

class _HostShellState extends State<HostShell> {
  int _index = 0;
  String _clock = '--:--:--';
  Timer? _clockTimer;
  final List<HostLogEntry> _logs = <HostLogEntry>[];
  bool _usb = true;
  bool _connecting = false;
  String? _usbSerial;
  String _connectError = '';
  final TextEditingController _tcpAddr = TextEditingController(
    text: '127.0.0.1:9000',
  );

  static const List<(String, String, String)> _nav = <(String, String, String)>[
    ('01', '运行总览', 'OPERATIONS'),
    ('02', '调谐', 'TUNING'),
    ('03', '波形', 'SCOPE'),
    ('04', '参数', 'PARAMETERS'),
    ('05', '终端', 'TERMINAL'),
    ('06', '固件', 'DFU'),
  ];

  @override
  void initState() {
    super.initState();
    final startTab = Platform.environment['G6618_START_TAB']?.toLowerCase();
    if (startTab != null) {
      const names = <String>[
        'overview',
        'tune',
        'scope',
        'params',
        'terminal',
        'dfu',
      ];
      final i = names.indexOf(startTab);
      if (i >= 0) _index = i;
    }
    _tickClock();
    _logs.add(HostLogEntry(_clock, 'INIT', '上位机界面初始化 · HOST TOOL'));
    _clockTimer = Timer.periodic(
      const Duration(seconds: 1),
      (_) => _tickClock(),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_refreshUsb());
    });
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    _tcpAddr.dispose();
    super.dispose();
  }

  void _tickClock() {
    final now = DateTime.now();
    final h = now.hour.toString().padLeft(2, '0');
    final m = now.minute.toString().padLeft(2, '0');
    final s = now.second.toString().padLeft(2, '0');
    if (mounted) setState(() => _clock = '$h:$m:$s');
  }

  void _log(String kind, String message) {
    final now = DateTime.now();
    final time =
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}:${now.second.toString().padLeft(2, '0')}';
    if (!mounted) return;
    setState(() => _logs.add(HostLogEntry(time, kind, message)));
    if (_logs.length > 80) _logs.removeAt(0);
  }

  Future<void> _stopAndLock() async {
    final ok = await widget.state.ctrlStop(lock: true);
    if (!mounted) return;
    final message = ok
        ? '本机已锁定 · 已请求受控停机，等待状态回读'
        : '本机已锁定 · 停机未确认：${widget.state.lastError}';
    _log(ok ? 'ACK' : 'ERR', message);
    showGuiToast(context, message, tone: ok ? ToastTone.warn : ToastTone.error);
  }

  Future<void> _minimizeWindow() async {
    try {
      await windowManager.minimize();
    } catch (_) {}
  }

  Future<void> _closeWindow() async {
    if (widget.state.firmwareBusy) {
      showGuiToast(context, "固件操作进行中，请等待结果", tone: ToastTone.warn);
      return;
    }
    try {
      await windowManager.close();
    } catch (_) {}
  }

  Future<void> _startDrag() async {
    try {
      await windowManager.startDragging();
    } catch (_) {}
  }

  Future<void> _refreshUsb() async {
    await widget.state.refreshUsbDevices();
    if (!mounted) return;
    setState(() {
      final hasCurrent = widget.state.usbDevices.any(
        (d) => d.serial == _usbSerial,
      );
      if (!hasCurrent) {
        _usbSerial = widget.state.usbDevices.isEmpty
            ? null
            : widget.state.usbDevices.first.serial;
      }
    });
  }

  Future<void> _connectFromRail() async {
    if (_connecting || widget.state.connected || widget.state.firmwareBusy) {
      return;
    }
    if (_usb &&
        (widget.state.usbDevices.length > 1 &&
            (_usbSerial == null ||
                _usbSerial!.isEmpty ||
                widget.state.usbDevices
                        .where((d) => d.serial == _usbSerial)
                        .length !=
                    1))) {
      showGuiToast(context, '请选择具有唯一序列号的设备', tone: ToastTone.warn);
      return;
    }
    final target = _usb
        ? (_usbSerial == null || _usbSerial!.isEmpty
              ? 'usb'
              : 'usb:$_usbSerial')
        : _tcpAddr.text.trim();
    if (!_usb && target.isEmpty) {
      showGuiToast(context, '请输入 TCP 地址', tone: ToastTone.warn);
      return;
    }
    setState(() {
      _connecting = true;
      _connectError = '';
    });
    final ok = await widget.state.connect(target);
    if (!mounted) return;
    setState(() {
      _connecting = false;
      _connectError = ok ? '' : widget.state.lastError;
    });
    if (ok) {
      _log(
        'OK',
        '已连接 ${widget.state.deviceName.isEmpty ? '设备' : widget.state.deviceName}',
      );
      showGuiToast(
        context,
        '已连接 ${widget.state.deviceName}',
        tone: ToastTone.success,
      );
    } else {
      _log('ERR', '连接失败：${_connectError.isEmpty ? '未知错误' : _connectError}');
    }
  }

  Future<void> _disconnect() async {
    if (!widget.state.connected) {
      await _connectFromRail();
      return;
    }
    if (_connecting) return;
    setState(() => _connecting = true);
    await widget.state.disconnect();
    if (!mounted) return;
    setState(() => _connecting = false);
    _usbSerial = null;
    _connectError = '';
    _log('LINK', widget.state.motionLocked ? '链路断开 · 本机运动锁保留' : '链路已断开');
    if (mounted) {
      showGuiToast(context, '设备已断开', tone: ToastTone.info);
    }
    // Rebuild the fresh USB list for the next manual connection.
    await _refreshUsb();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.state,
      builder: (context, _) {
        final p = GuiPalette.of(context);
        return Scaffold(
          body: Container(
            decoration: BoxDecoration(color: p.bgBase),
            child: Column(
              children: <Widget>[
                _topbar(context),
                _resourceBar(context),
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      _systemRail(context),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(6, 5, 6, 5),
                          child: _page(context),
                        ),
                      ),
                    ],
                  ),
                ),
                _statusBar(context),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _page(BuildContext context) {
    return switch (_index) {
      0 => HostOverviewPage(
        state: widget.state,
        logs: _logs,
        onLog: _log,
        onOpenTune: () => setState(() => _index = 1),
        onOpenScope: () => setState(() => _index = 2),
      ),
      1 => HostTunePage(state: widget.state, onLog: _log),
      2 => HostScopePage(state: widget.state),
      3 => HostParamsPage(state: widget.state),
      4 => HostTerminalPage(state: widget.state),
      5 => HostDfuPage(state: widget.state),
      _ => const SizedBox.shrink(),
    };
  }

  Widget _topbar(BuildContext context) {
    final p = GuiPalette.of(context);
    final t = GuiTypeScale.of(context);
    final right = Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        SizedBox(
          width: 78,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerRight,
            child: Text(
              _clock,
              maxLines: 1,
              style: t.data.copyWith(fontSize: 18, color: p.fgStrong),
            ),
          ),
        ),
        const SizedBox(width: 5),
        _iconSquare(
          icon: widget.lightTheme ? Icons.dark_mode : Icons.light_mode,
          onTap: widget.onToggleTheme,
        ),
        const SizedBox(width: 4),
        Tooltip(
          message: '受控停止并锁定本机运动控制（非硬件急停）',
          child: _iconSquare(
            icon: Icons.stop_circle_outlined,
            color: p.stFault,
            onTap: _stopAndLock,
          ),
        ),
        const SizedBox(width: 4),
        _iconSquare(icon: Icons.remove, onTap: _minimizeWindow),
        const SizedBox(width: 4),
        _iconSquare(icon: Icons.close, onTap: _closeWindow),
      ],
    );
    return SizedBox(
      height: 62,
      child: Stack(
        children: <Widget>[
          Container(
            decoration: BoxDecoration(
              color: p.bgPanel,
              border: Border(bottom: BorderSide(color: p.line)),
            ),
            child: Row(
              children: <Widget>[
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onPanStart: (_) => _startDrag(),
                  onDoubleTap: () async {
                    try {
                      if (await windowManager.isMaximized()) {
                        await windowManager.unmaximize();
                      } else {
                        await windowManager.maximize();
                      }
                    } catch (_) {}
                  },
                  child: SizedBox(
                    width: 238,
                    child: Row(
                      children: <Widget>[
                        const SizedBox(width: 10),
                        const BrandEmblem(size: 48),
                        const SizedBox(width: 9),
                        Expanded(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerLeft,
                                child: Row(
                                  children: <Widget>[
                                    Text(
                                      HostShell.productName,
                                      style: t.data.copyWith(
                                        fontSize: 26,
                                        fontWeight: FontWeight.bold,
                                        height: 0.95,
                                        color: p.fgStrong,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 5,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        border: Border.all(
                                          color: p.accent.withValues(
                                            alpha: 0.65,
                                          ),
                                        ),
                                        color: p.accent.withValues(alpha: 0.08),
                                      ),
                                      child: Text(
                                        'MOTION CONTROL',
                                        style: t.label.copyWith(
                                          fontSize: 10,
                                          color: p.accent,
                                          letterSpacing: 0.8,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                '运动控制上位机 / MOTION CONTROL HOST',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: t.label.copyWith(
                                  fontSize: 10,
                                  letterSpacing: 0.18,
                                  color: p.fgDim,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(right: 282, left: 8),
                    child: Center(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          for (var i = 0; i < _nav.length; i++)
                            SizedBox(
                              width: 104,
                              child: _navTab(
                                context,
                                i,
                                _nav[i].$1,
                                _nav[i].$2,
                                _nav[i].$3,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Positioned(right: 8, top: 16, child: right),
        ],
      ),
    );
  }

  Widget _navTab(
    BuildContext context,
    int index,
    String number,
    String zh,
    String en,
  ) {
    final p = GuiPalette.of(context);
    final t = GuiTypeScale.of(context);
    final active = _index == index;
    final ink = active ? (p.isLight ? p.bgPanel : p.stNormal) : p.fgStrong;

    return GestureDetector(
      onTap: () {
        if (widget.state.firmwareBusy || widget.state.sendingMotion) {
          showGuiToast(context, '操作进行中，请等待结果', tone: ToastTone.warn);
          return;
        }
        setState(() => _index = index);
      },
      child: Container(
        margin: const EdgeInsets.fromLTRB(1, 5, 1, 4),
        decoration: BoxDecoration(
          color: active ? (p.isLight ? p.fgStrong : p.bgActive) : p.bgPanel,
          border: Border(
            top: BorderSide(color: active ? ink : p.line, width: 2),
            left: BorderSide(color: active && !p.isLight ? ink : p.line),
            right: BorderSide(color: active && !p.isLight ? ink : p.line),
          ),
        ),
        child: CustomPaint(
          painter: _TabMark(p, active),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  CustomPaint(
                    size: const Size.square(17),
                    painter: _PanelGlyph(
                      index,
                      active
                          ? ink
                          : p.isLight
                          ? p.line
                          : p.accent,
                      p.isLight,
                    ),
                  ),
                  const SizedBox(width: 5),
                  Text(
                    zh,
                    style: t.hostHeading.copyWith(fontSize: 14, color: ink),
                  ),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                '$number  $en',
                style: t.instrument.copyWith(
                  fontSize: 11,
                  height: 1,
                  color: active ? ink : p.fgMute,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _iconSquare({
    required IconData icon,
    required VoidCallback onTap,
    Color? color,
  }) {
    final p = GuiPalette.of(context);
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 30,
        height: 30,
        decoration: BoxDecoration(
          border: Border.all(color: color?.withValues(alpha: 0.65) ?? p.line),
          color: color != null && p.isLight ? color : p.bgPanel,
        ),
        child: Icon(
          icon,
          size: 18,
          color: color != null && p.isLight ? p.bgPanel : color ?? p.fgStrong,
        ),
      ),
    );
  }

  Widget _resourceBar(BuildContext context) {
    final p = GuiPalette.of(context);
    final t = GuiTypeScale.of(context);
    final s = widget.state;
    final status = s.liveStatus ? s.status : null;
    final flags = s.latchedFlags | (status?.faultFlags ?? 0);
    final items = <(IconData, String, String, String, Color)>[
      (
        Icons.link,
        'LINK',
        s.connected ? s.transport : 'OFF',
        s.connected ? 'ONLINE' : 'NO LINK',
        s.connected ? p.stNormal : p.stWarn,
      ),
      (Icons.memory, 'DEV', s.connected ? s.deviceName : '—', '', p.fgDim),
      (
        Icons.bolt,
        'CONTROL',
        status == null
            ? '—'
            : status.motorRunning
            ? 'RUN'
            : 'IDLE',
        'FOC',
        p.valueCyan,
      ),
      (
        Icons.speed,
        'RTT',
        s.rttMs?.toStringAsFixed(1) ?? '—',
        'ms',
        p.valueGreen,
      ),
      (
        Icons.tune,
        'REQUEST',
        switch (s.ctrlMode) {
          1 => 'TORQUE',
          2 => 'SPEED',
          3 => 'POSITION',
          _ => '—',
        },
        'HOST',
        p.valueMagenta,
      ),
      (
        Icons.warning_amber,
        'FAULT',
        status == null && flags == 0 ? '—' : '0x${flags.toRadixString(16)}',
        flags == 0 ? '' : 'FAULT',
        flags == 0 ? p.fgDim : p.stFault,
      ),
      (Icons.usb, 'CDC', s.serialPorts.length.toString(), 'PORTS', p.fgDim),
      (
        Icons.info_outline,
        'PROTO',
        s.connected ? 'v${s.protoMajor}.${s.protoMinor}' : '—',
        '',
        p.fgMute,
      ),
    ];
    return Container(
      height: 34,
      decoration: BoxDecoration(
        color: p.bgRaise,
        border: Border(bottom: BorderSide(color: p.lineDim)),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: <Widget>[
            for (final item in items)
              SizedBox(
                width: 168,
                child: _resItem(t, item.$1, item.$2, item.$3, item.$4, item.$5),
              ),
          ],
        ),
      ),
    );
  }

  Widget _resItem(
    GuiTypeScale t,
    IconData icon,
    String label,
    String value,
    String sub,
    Color color,
  ) {
    final p = GuiPalette.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 7),
      child: Row(
        children: <Widget>[
          Icon(icon, size: 15, color: color),
          const SizedBox(width: 5),
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    label,
                    style: t.label.copyWith(fontSize: 11, color: p.fgMute),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    value,
                    style: t.dense.copyWith(fontSize: 12, color: color),
                  ),
                  const SizedBox(width: 4),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 80),
                    child: Text(
                      sub,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.label.copyWith(fontSize: 10, color: p.fgMute),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _systemRail(BuildContext context) {
    final p = GuiPalette.of(context);
    final t = GuiTypeScale.of(context);
    final s = widget.state;
    return Container(
      width: 176,
      decoration: BoxDecoration(
        color: p.bgPanel,
        border: Border(right: BorderSide(color: p.line)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Container(
            height: 38,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: p.lineDim)),
            ),
            child: Row(
              children: <Widget>[
                Text('系统 / 设备', style: t.hostHeading.copyWith(fontSize: 14)),
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerRight,
                    child: Text(
                      'SYSTEM',
                      style: t.label.copyWith(fontSize: 11, color: p.fgMute),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 2),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: GestureDetector(
                    onTap: s.connected
                        ? null
                        : () => setState(() => _usb = true),
                    child: HostChip(
                      label: 'USB',
                      color: p.valueGreen,
                      filled: _usb,
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: GestureDetector(
                    onTap: s.connected
                        ? null
                        : () => setState(() => _usb = false),
                    child: HostChip(
                      label: 'TCP',
                      color: p.accent,
                      filled: !_usb,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 3, 8, 1),
            child: _usb
                ? Row(
                    children: <Widget>[
                      Expanded(
                        child: Container(
                          height: 24,
                          padding: const EdgeInsets.symmetric(horizontal: 3),
                          decoration: BoxDecoration(
                            border: Border.all(color: p.lineDim),
                            color: p.bgBase.withValues(alpha: 0.35),
                          ),
                          child: DropdownButtonHideUnderline(
                            child: DropdownButton<String>(
                              isExpanded: true,
                              isDense: true,
                              value:
                                  widget.state.usbDevices
                                          .where((d) => d.serial == _usbSerial)
                                          .length ==
                                      1
                                  ? _usbSerial
                                  : null,
                              hint: Text(
                                widget.state.loadingUsbDevices
                                    ? '扫描 USB…'
                                    : '选择 USB 设备',
                                style: t.dense.copyWith(
                                  fontFamilyFallback: GuiTypeScale.zhFallback,
                                  fontSize: 12,
                                  color: p.fgMute,
                                ),
                              ),
                              dropdownColor: p.bgPanel,
                              style: t.dense.copyWith(
                                fontSize: 11,
                                color: p.fgStrong,
                              ),
                              items: <DropdownMenuItem<String>>[
                                for (final d in widget.state.usbDevices.where(
                                  (device) =>
                                      widget.state.usbDevices
                                          .where(
                                            (d) => device.serial == d.serial,
                                          )
                                          .length ==
                                      1,
                                ))
                                  DropdownMenuItem<String>(
                                    value: d.serial,
                                    child: Text(
                                      '${d.product} · ${d.serial.isEmpty ? 'NO SN' : d.serial}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                              ],
                              onChanged: s.connected
                                  ? null
                                  : (v) => setState(() => _usbSerial = v),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 3),
                      GestureDetector(
                        onTap: s.connected || _connecting ? null : _refreshUsb,
                        child: Container(
                          width: 24,
                          height: 24,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            border: Border.all(color: p.lineDim),
                          ),
                          child: Icon(Icons.refresh, size: 13, color: p.fgDim),
                        ),
                      ),
                    ],
                  )
                : SizedBox(
                    height: 24,
                    child: TextField(
                      controller: _tcpAddr,
                      enabled: !s.connected && !_connecting,
                      style: t.dense.copyWith(fontSize: 11, color: p.fgStrong),
                      decoration: InputDecoration(
                        isDense: true,
                        hintText: '127.0.0.1:9000',
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 5,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.zero,
                          borderSide: BorderSide(color: p.lineDim),
                        ),
                      ),
                    ),
                  ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
            child: GuiButton(
              label: s.connected ? '断开链路' : (_connecting ? '连接中…' : '连接设备'),
              icon: s.connected ? Icons.link_off : Icons.link,
              variant: s.connected
                  ? GuiButtonVariant.danger
                  : GuiButtonVariant.primary,
              onPressed: _connecting || s.firmwareBusy
                  ? null
                  : (s.connected ? _disconnect : _connectFromRail),
            ),
          ),
          if (_connectError.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 4),
              child: Text(
                _connectError,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: t.label.copyWith(fontSize: 11, color: p.stFault),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 2, 8, 5),
            child: Column(
              children: <Widget>[
                _railRow(
                  t,
                  '设备',
                  s.connected && s.deviceName.isNotEmpty ? s.deviceName : '—',
                  p.valueCyan,
                ),
                _railRow(
                  t,
                  '协议',
                  s.connected ? 'v${s.protoMajor}.${s.protoMinor}' : '—',
                ),
                _railRow(
                  t,
                  '能力',
                  s.connected
                      ? '0x${s.capabilities.toRadixString(16).toUpperCase()}'
                      : '—',
                ),
                _railRow(
                  t,
                  '传输',
                  s.connected ? s.transport : '—',
                  p.valueMagenta,
                ),
              ],
            ),
          ),
          Container(height: 1, color: p.lineDim),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 7, 8, 5),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Text(
                      'LINK / 链路',
                      style: t.caption.copyWith(fontSize: 10, color: p.fgDim),
                    ),
                    const Spacer(),
                    Text(
                      s.connected ? s.transport : 'OFF',
                      style: t.label.copyWith(
                        fontSize: 11,
                        color: s.connected ? p.stNormal : p.stWarn,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 5),
                Row(
                  children: List<Widget>.generate(
                    8,
                    (i) => Expanded(
                      child: Container(
                        height: 18,
                        margin: const EdgeInsets.only(right: 2),
                        color: s.connected
                            ? p.accent.withValues(alpha: 0.25 + i * 0.07)
                            : p.lineDim.withValues(alpha: 0.45),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Row(
                  children: <Widget>[
                    Text(
                      'RTT',
                      style: t.label.copyWith(fontSize: 11, color: p.fgMute),
                    ),
                    const Spacer(),
                    Text(
                      s.rttMs == null
                          ? '—'
                          : '${s.rttMs!.toStringAsFixed(1)} ms',
                      style: t.label.copyWith(
                        fontSize: 11,
                        color: s.connected ? p.stNormal : p.fgMute,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Container(height: 1, color: p.lineDim),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 7, 8, 5),
            child: Column(
              children: <Widget>[
                _railRow(
                  t,
                  '串口数',
                  s.serialPorts.length.toString(),
                  p.valueGreen,
                ),
                _railRow(t, 'VID:PID', '34B7:6618', p.valueMagenta),
                _railRow(t, 'DFU', '34B7:6619', p.valueMagenta),
              ],
            ),
          ),
          Container(height: 1, color: p.lineDim),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Text(
                        'PHASE VECTOR',
                        style: t.label.copyWith(fontSize: 11, color: p.fgMute),
                      ),
                      Expanded(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerRight,
                          child: Text(
                            'U · V · W',
                            style: t.label.copyWith(
                              fontSize: 11,
                              color: p.fgDim,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Expanded(
                    child: SizedBox.expand(
                      child: RepaintBoundary(
                        child: CustomPaint(
                          painter: _PhaseMiniPainter(palette: p),
                        ),
                      ),
                    ),
                  ),
                  Row(
                    children: <Widget>[
                      Text(
                        '相位示意',
                        style: t.label.copyWith(
                          fontSize: 11,
                          color: p.valueCyan,
                        ),
                      ),
                      Expanded(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerRight,
                          child: Text(
                            'SCHEMATIC',
                            style: t.label.copyWith(
                              fontSize: 11,
                              color: p.valueGreen,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 5, 8, 8),
            child: Row(
              children: <Widget>[
                Text(
                  'ALICE DYNAMIC',
                  style: t.caption.copyWith(fontSize: 10, color: p.fgMute),
                ),
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerRight,
                    child: Text(
                      s.connected ? 'ONLINE' : 'OFFLINE',
                      style: t.label.copyWith(
                        fontSize: 11,
                        color: p.valueOrange,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _railRow(GuiTypeScale t, String key, String value, [Color? color]) {
    final p = GuiPalette.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2.5),
      child: Row(
        children: <Widget>[
          Text(key, style: t.label.copyWith(fontSize: 11, color: p.fgMute)),
          const Spacer(),
          Flexible(
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: t.dense.copyWith(fontSize: 12, color: color ?? p.fg),
            ),
          ),
        ],
      ),
    );
  }

  Widget _statusBar(BuildContext context) {
    final p = GuiPalette.of(context);
    final t = GuiTypeScale.of(context);
    return Container(
      height: 25,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: p.bgPanel,
        border: Border(top: BorderSide(color: p.line)),
      ),
      child: Row(
        children: <Widget>[
          Text(
            HostShell.productName,
            style: t.dense.copyWith(fontSize: 11, color: p.fgStrong),
          ),
          const SizedBox(width: 8),
          Text(
            'MOTION CONTROL / HOST TOOL',
            style: t.label.copyWith(fontSize: 11, color: p.fgMute),
          ),
          const Spacer(),
          Text(
            'USB CDC · DFU 1.1 · ENCODER KTH7823 ×2 · FOC SVPWM',
            style: t.label.copyWith(fontSize: 11, color: p.fgMute),
          ),
          const Spacer(),
          Text('G6618', style: t.label.copyWith(fontSize: 11, color: p.fgDim)),
          const SizedBox(width: 8),
          Text(
            widget.state.motionLocked
                ? '本机运动锁定 · 总览解锁'
                : widget.state.stopping
                ? 'STOPPING'
                : widget.state.liveStatus
                ? 'LIVE'
                : 'STANDBY',
            style: t.label.copyWith(
              fontSize: 11,
              color: widget.state.motionLocked
                  ? p.stFault
                  : widget.state.liveStatus
                  ? p.stNormal
                  : p.valueOrange,
            ),
          ),
        ],
      ),
    );
  }
}

class _PhaseMiniPainter extends CustomPainter {
  _PhaseMiniPainter({required this.palette});

  final GuiPalette palette;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    // Preserve the full set of tick marks even on the minimum-height window.
    final hasPlate = size.height >= 166;
    final plateScale = math.min(size.width / 159, size.height / 245);
    final phaseHeight = size.height - (hasPlate ? 94 * plateScale : 0);
    final c = Offset(size.width / 2, phaseHeight / 2);
    final r = math.min(size.width, phaseHeight) * 0.38;
    if (hasPlate) {
      canvas.save();
      canvas.translate(
        (size.width - 159 * plateScale) / 2,
        phaseHeight + 3 * plateScale,
      );
      canvas.scale(plateScale);
      _motorPlate(canvas);
      canvas.restore();
    }
    canvas.drawCircle(
      c,
      r + 6,
      Paint()
        ..style = PaintingStyle.stroke
        ..color = palette.line,
    );
    for (var i = 0; i < 36; i++) {
      final theta = i * math.pi / 18;
      final axis = Offset(math.cos(theta), math.sin(theta));
      canvas.drawLine(
        c + axis * (r - 2),
        c + axis * (r + (i % 3 == 0 ? 6 : 2)),
        Paint()..color = palette.line,
      );
    }
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = palette.lineDim,
    );
    for (var i = 0; i < 3; i++) {
      final a = -math.pi / 2 + i * math.pi * 2 / 3;
      final color = <Color>[
        palette.valueCyan,
        palette.valueGreen,
        palette.valueMagenta,
      ][i];
      final p = c + Offset(math.cos(a) * r, math.sin(a) * r);
      canvas.drawLine(
        c,
        p,
        Paint()
          ..color = color.withValues(alpha: 0.82)
          ..strokeWidth = 2,
      );
      canvas.drawCircle(p, 2.4, Paint()..color = color);
    }
    canvas.drawCircle(c, 3, Paint()..color = palette.fgDim);
  }

  // Decorative motor engraving, below the existing phase diagram. No hit area.
  void _motorPlate(Canvas canvas) {
    final p = palette;
    final ink = p.isLight ? p.fgStrong : p.accent;
    final paper = p.bgPanel;
    final line = Paint()
      ..color = ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.1;
    final fill = Paint()..color = paper;
    canvas.save();
    canvas.clipRect(const Rect.fromLTWH(0, 0, 159, 88));
    if (p.isLight) {
      canvas.drawCircle(const Offset(95, 43), 42, Paint()..color = p.accent);
      canvas.drawPath(
        Path()
          ..moveTo(0, 76)
          ..lineTo(159, 3)
          ..lineTo(0, 87)
          ..close(),
        Paint()..color = ink,
      );
    } else {
      for (var x = 5.0; x < 159; x += 10) {
        for (var y = 4.0; y < 88; y += 10) {
          canvas.drawCircle(Offset(x, y), 0.7, Paint()..color = p.line);
        }
      }
    }
    canvas.translate(78, 46);
    canvas.rotate(-0.28);
    void drum(double x, double length, double radius) {
      final face = Rect.fromCenter(
        center: Offset(x, 0),
        width: radius * 1.18,
        height: radius * 2,
      );
      canvas.drawOval(face.shift(Offset(length, 0)), fill);
      canvas.drawOval(face.shift(Offset(length, 0)), line);
      canvas.drawRect(Rect.fromLTRB(x, -radius, length + x, radius), fill);
      for (final sign in [-1, 1]) {
        canvas.drawLine(
          Offset(x, radius * sign),
          Offset(x + length, radius * sign),
          line,
        );
      }
      canvas.drawOval(face, fill);
      canvas.drawOval(face, line);
    }

    drum(31, 17, 23);
    drum(8, 28, 26);
    for (var j = 0; j < 8; j++) {
      final y = 7.0 + j * 2;
      canvas.drawLine(Offset(24, y), Offset(49 - j * 1.2, y), line);
    }
    for (var i = 0; i < 7; i++) {
      canvas.drawOval(
        Rect.fromCenter(center: Offset(9 - i * 3.0, 0), width: 29, height: 45),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..color = p.isLight ? p.accent : p.stFault,
      );
    }
    drum(-26, 17, 28);
    drum(-32, 6, 31);
    drum(-39, 7, 17);
    drum(-63, 25, 7);
    for (var i = 0; i < 8; i++) {
      final a = i * math.pi / 4;
      canvas.drawCircle(
        Offset(-32 + 14 * math.cos(a), 25 * math.sin(a)),
        1.4,
        Paint()..color = ink,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _PhaseMiniPainter old) => old.palette != palette;
}

class _TabMark extends CustomPainter {
  const _TabMark(this.palette, this.active);
  final GuiPalette palette;
  final bool active;

  @override
  void paint(Canvas canvas, Size size) {
    if (active && palette.isLight) {
      canvas.drawPath(
        Path()
          ..lineTo(16, 0)
          ..lineTo(0, 27)
          ..close(),
        Paint()..color = palette.accent,
      );
    }
    canvas.drawLine(
      Offset(0, size.height - 1),
      Offset(size.width, size.height - 1),
      Paint()
        ..strokeWidth = active ? 2 : 1
        ..color = active
            ? (palette.isLight ? palette.accent : palette.stNormal)
            : palette.line,
    );
  }

  @override
  bool shouldRepaint(_TabMark old) =>
      old.active != active || old.palette != palette;
}

class _PanelGlyph extends CustomPainter {
  const _PanelGlyph(this.index, this.ink, this.bold);
  final int index;
  final Color ink;
  final bool bold;
  @override
  void paint(Canvas canvas, Size size) {
    final pen = Paint()
      ..color = ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = bold ? 2 : 1.5;
    void line(double x, double y, double a, double b) =>
        canvas.drawLine(Offset(x, y), Offset(a, b), pen);
    void box(double x, double y, double w, double h) =>
        canvas.drawRect(Rect.fromLTWH(x, y, w, h), pen);
    switch (index) {
      case 0:
        canvas.drawCircle(const Offset(8.5, 8.5), 6.5, pen);
        line(8.5, 8.5, 13, 4);
        line(0, 8.5, 4, 8.5);
        line(13, 8.5, 17, 8.5);
        line(8.5, 13, 8.5, 17);
      case 1:
        for (final y in [3.0, 8.5, 14.0]) {
          final x = y == 8.5 ? 10.0 : 4.0;
          line(0, y, x, y);
          box(x, y - 1.5, 3, 3);
          line(x + 3, y, 17, y);
        }
      case 2:
        canvas.drawPath(
          Path()
            ..moveTo(0, 10)
            ..lineTo(4, 10)
            ..lineTo(7, 3)
            ..lineTo(10, 14)
            ..lineTo(13, 7)
            ..lineTo(17, 7),
          pen,
        );
      case 3:
        box(1.5, 2, 14, 13);
        line(6, 2, 6, 15);
        line(2, 6, 15, 6);
        line(2, 10.5, 15, 10.5);
      case 4:
        line(1, 3, 7, 8.5);
        line(7, 8.5, 1, 14);
        line(8, 14, 16, 14);
      case 5:
        box(3.5, 3.5, 10, 10);
        box(7, 7, 3, 3);
        for (final a in [5.0, 8.5, 12.0]) {
          line(a, 0, a, 3);
          line(a, 14, a, 17);
          line(0, a, 3, a);
          line(14, a, 17, a);
        }
    }
  }

  @override
  bool shouldRepaint(_PanelGlyph old) =>
      old.index != index || old.ink != ink || old.bold != bold;
}
