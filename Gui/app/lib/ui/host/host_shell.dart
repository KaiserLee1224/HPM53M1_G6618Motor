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
  final List<HostLogEntry> _logs = <HostLogEntry>[
    const HostLogEntry('00:00:00', 'INIT', '上位机界面初始化 · HOST TOOL'),
    const HostLogEntry('00:00:01', 'LINK', '等待传输链路'),
  ];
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
    _clockTimer = Timer.periodic(
      const Duration(seconds: 1),
      (_) => _tickClock(),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_refreshUsb());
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

  Future<void> _estop() async {
    if (!widget.state.connected) {
      _log('ERR', 'E-STOP：未连接设备');
      showGuiToast(context, '未连接设备', tone: ToastTone.warn);
      return;
    }
    final ok = await widget.state.ctrlStop();
    _log(
      ok ? 'OK' : 'ERR',
      ok ? 'E-STOP 指令已发送' : 'E-STOP 失败：${widget.state.lastError}',
    );
    if (mounted)
      showGuiToast(
        context,
        ok ? '已发送停止指令' : '停止失败：${widget.state.lastError}',
        tone: ok ? ToastTone.success : ToastTone.error,
      );
  }

  Future<void> _minimizeWindow() async {
    try {
      await windowManager.minimize();
    } catch (_) {}
  }

  Future<void> _closeWindow() async {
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
    if (_connecting || widget.state.connected) return;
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
    await widget.state.disconnect();
    _usbSerial = null;
    _connectError = '';
    _log('LINK', '链路已断开');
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
        _iconSquare(
          icon: Icons.stop_circle_outlined,
          color: p.stFault,
          onTap: _estop,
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
              gradient: LinearGradient(
                colors: <Color>[
                  p.bgPanel.withValues(alpha: 0.98),
                  p.bgRaise.withValues(alpha: 0.55),
                  p.bgPanel.withValues(alpha: 0.98),
                ],
              ),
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
                                      'HAJIMI Dynamic',
                                      style: t.data.copyWith(
                                        fontSize: 24,
                                        height: 0.8,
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
                                          fontSize: 5,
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
                                  fontSize: 6,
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
    return GestureDetector(
      onTap: () => setState(() => _index = index),
      child: Container(
        margin: const EdgeInsets.fromLTRB(1, 5, 1, 4),
        decoration: BoxDecoration(
          color: active ? p.accent.withValues(alpha: 0.18) : Colors.transparent,
          border: Border(
            top: BorderSide(
              color: active ? p.accent : Colors.transparent,
              width: 2,
            ),
            left: BorderSide(color: p.lineDim.withValues(alpha: 0.55)),
            right: BorderSide(color: p.lineDim.withValues(alpha: 0.55)),
          ),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            Text(
              number,
              style: t.label.copyWith(
                fontSize: 6,
                color: active ? p.accent : p.fgMute,
                letterSpacing: 0.8,
              ),
            ),
            Text(
              zh,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: t.body.copyWith(
                fontSize: 11,
                color: active ? p.fgStrong : p.fgDim,
              ),
            ),
            Text(
              en,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: t.label.copyWith(
                fontSize: 5,
                color: active ? p.accent : p.fgMute,
              ),
            ),
          ],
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
          color: p.bgBase.withValues(alpha: 0.25),
        ),
        child: Icon(icon, size: 16, color: color ?? p.fgDim),
      ),
    );
  }

  Widget _resourceBar(BuildContext context) {
    final p = GuiPalette.of(context);
    final t = GuiTypeScale.of(context);
    final s = widget.state;
    final items = <(IconData, String, String, String, Color)>[
      (
        Icons.link,
        'LINK',
        s.connected ? 'ONLINE' : 'OFF',
        s.connected ? 'TCP · OK' : 'NO LINK',
        s.connected ? p.stNormal : p.stWarn,
      ),
      (Icons.memory, 'NODE', '01', s.connected ? s.deviceName : '—', p.fgDim),
      (
        Icons.bolt,
        'CONTROL',
        s.status?.motorRunning == true ? 'RUN' : 'FOC SVPWM',
        'MODE ${s.ctrlMode == 0 ? '—' : s.ctrlMode}',
        p.valueCyan,
      ),
      (Icons.speed, 'LOOP', '1.000 kHz', 'CTRL TASK', p.valueGreen),
      (
        Icons.tune,
        'MODE',
        s.ctrlMode == 1 ? 'TORQUE' : (s.ctrlMode == 3 ? 'POSITION' : 'SPEED'),
        'MOTION',
        p.valueMagenta,
      ),
      (
        Icons.warning_amber,
        'FAULT',
        '${s.latchedFlags}',
        s.latchedFlags == 0 ? 'NONE' : 'LATCHED',
        s.latchedFlags == 0 ? p.fgDim : p.stFault,
      ),
      (Icons.usb, 'CDC', '—', 'USB TERMINAL', p.fgDim),
      (
        Icons.check_circle_outline,
        'READY',
        s.connected ? 'READY' : 'WAIT',
        'HOST',
        s.connected ? p.stNormal : p.stWarn,
      ),
      (Icons.info_outline, 'BUILD', '0.1', 'VISUAL PROOF', p.fgMute),
    ];
    return Container(
      height: 34,
      decoration: BoxDecoration(
        color: p.bgBase.withValues(alpha: 0.22),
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
          Icon(icon, size: 12, color: color),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: t.label.copyWith(fontSize: 8, color: p.fgMute),
            ),
          ),
          const SizedBox(width: 5),
          Flexible(
            flex: 2,
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: t.dense.copyWith(fontSize: 10, color: color),
            ),
          ),
          const SizedBox(width: 4),
          Flexible(
            flex: 2,
            child: Text(
              sub,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: t.label.copyWith(fontSize: 7, color: p.fgMute),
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
        color: p.bgPanel.withValues(alpha: 0.55),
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
                Text(
                  '系统 / 设备',
                  style: t.body.copyWith(fontSize: 11, color: p.fgDim),
                ),
                const Spacer(),
                Text(
                  'SYSTEM',
                  style: t.label.copyWith(fontSize: 7, color: p.fgMute),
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
                              value: _usbSerial,
                              hint: Text(
                                widget.state.loadingUsbDevices
                                    ? '扫描 USB…'
                                    : '选择 USB 设备',
                                style: t.dense.copyWith(
                                  fontSize: 8,
                                  color: p.fgMute,
                                ),
                              ),
                              dropdownColor: p.bgPanel,
                              style: t.dense.copyWith(
                                fontSize: 8,
                                color: p.fgStrong,
                              ),
                              items: <DropdownMenuItem<String>>[
                                for (final d in widget.state.usbDevices)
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
                      style: t.dense.copyWith(fontSize: 9, color: p.fgStrong),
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
              onPressed: _connecting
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
                style: t.label.copyWith(fontSize: 7, color: p.stFault),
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
                _railRow(t, '节点', '01', p.valueMagenta),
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
                      style: t.label.copyWith(fontSize: 9, color: p.fgDim),
                    ),
                    const Spacer(),
                    Text(
                      s.connected ? 'TCP' : 'OFF',
                      style: t.label.copyWith(
                        fontSize: 8,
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
                      'NODE 01',
                      style: t.label.copyWith(fontSize: 7, color: p.fgMute),
                    ),
                    const Spacer(),
                    Text(
                      s.connected ? 'STABLE' : '—',
                      style: t.label.copyWith(
                        fontSize: 7,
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
                _railRow(t, '端口', '—', p.valueGreen),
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
                        style: t.label.copyWith(fontSize: 6, color: p.fgMute),
                      ),
                      const Spacer(),
                      Text(
                        'U · V · W',
                        style: t.label.copyWith(fontSize: 5, color: p.fgDim),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Expanded(
                    child: CustomPaint(painter: _PhaseMiniPainter(palette: p)),
                  ),
                  Row(
                    children: <Widget>[
                      Text(
                        'U 124.6°',
                        style: t.label.copyWith(
                          fontSize: 5,
                          color: p.valueCyan,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        'V 244.6°',
                        style: t.label.copyWith(
                          fontSize: 5,
                          color: p.valueGreen,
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
                  'VISUAL PROOF 0.1',
                  style: t.label.copyWith(fontSize: 5, color: p.fgMute),
                ),
                const Spacer(),
                Text(
                  'NO HW',
                  style: t.label.copyWith(fontSize: 5, color: p.valueOrange),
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
          Text(key, style: t.label.copyWith(fontSize: 8, color: p.fgMute)),
          const Spacer(),
          Flexible(
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: t.dense.copyWith(fontSize: 10, color: color ?? p.fg),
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
            'HAJIMI',
            style: t.dense.copyWith(fontSize: 9, color: p.fgStrong),
          ),
          const SizedBox(width: 8),
          Text(
            'MOTION CONTROL / HOST TOOL',
            style: t.label.copyWith(fontSize: 6, color: p.fgMute),
          ),
          const Spacer(),
          Text(
            'USB CDC · DFU 1.1 · ENCODER KTH7823 ×2 · FOC SVPWM',
            style: t.label.copyWith(fontSize: 5, color: p.fgMute),
          ),
          const Spacer(),
          Text('REV 0.1', style: t.label.copyWith(fontSize: 6, color: p.fgDim)),
          const SizedBox(width: 8),
          Text(
            widget.state.connected ? 'LIVE' : 'STANDBY',
            style: t.label.copyWith(
              fontSize: 6,
              color: widget.state.connected ? p.stNormal : p.valueOrange,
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
    final c = Offset(size.width / 2, size.height / 2);
    final r = math.min(size.width, size.height) * 0.38;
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

  @override
  bool shouldRepaint(covariant _PhaseMiniPainter old) => old.palette != palette;
}
