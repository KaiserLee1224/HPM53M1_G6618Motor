/// USB v1 的 apply 只表达时机，不含 Flash 能力。仅对已审计的 G6618 名称
/// 给出结论；设备仍决定有哪些参数、类型、值和范围。详见 docs/parameter-retention.md。
library;

import '../bridge/frb/api.dart' show ParamMetaDto;

enum Retention {
  saved('可保存'),
  volatile('仅 RAM'),
  compiled('需重编'),
  overrideRisk('可能覆盖'),
  bypassed('启动忽略'),
  nt25('可保存*'),
  unknown('待核实');

  const Retention(this.label);
  final String label;
}

enum _Route { mprm, sprm, fcur, fenc, pid, both, nt25, hwt1, ram, build }

// 逐项白名单：新固件出现未知字段时，不能按前缀承诺掉电保持。
const _routes = <String, _Route>{
  'motor.pole_pairs': _Route.mprm,
  'motor.rs_ohm': _Route.fcur,
  'motor.ls_h': _Route.fcur,
  'motor.ke_vs_per_rad': _Route.mprm,
  'motor.flux_linkage_wb': _Route.mprm,
  'motor.kt_nm_per_a': _Route.mprm,
  'motor.i_rated_a': _Route.mprm,
  'motor.i_peak_10s_a': _Route.mprm,
  'motor.i_peak_2s_a': _Route.mprm,
  'motor.vbus_nom_v': _Route.mprm,
  'motor.rpm_max': _Route.mprm,
  'motor.inertia_kgm2': _Route.mprm,
  'motor.load_inertia_kgm2': _Route.mprm,
  'motor.torque_rated_nm': _Route.mprm,
  'motor.torque_peak_10s_nm': _Route.mprm,
  'motor.reducer_ratio': _Route.mprm,
  'motor.encoder.resolution_bits': _Route.mprm,
  'motor.encoder.rotor_ring_teeth': _Route.mprm,
  'motor.encoder.rotor_pinion_teeth': _Route.mprm,
  'motor.encoder.output_pinion_teeth': _Route.mprm,
  'motor.encoder.rotor_ratio': _Route.mprm,
  'motor.encoder.output_ratio': _Route.mprm,
  'motor.encoder.electrical_offset_rad': _Route.fenc,
  'motor.encoder.direction': _Route.fenc,
  'motor.encoder.electrical_offset_valid': _Route.fenc,
  'motor.protection.thermal_t_lower_c': _Route.mprm,
  'motor.protection.thermal_t_upper_c': _Route.mprm,
  'motor.protection.thermal_t_trip_c': _Route.mprm,
  'motor.protection.thermal_tau_s': _Route.mprm,
  'motor.protection.stall_vel_rad_s': _Route.mprm,
  'motor.protection.stall_vel_floor_rad_s': _Route.mprm,
  'motor.protection.stall_iq_ratio': _Route.mprm,
  'motor.protection.stall_ms': _Route.mprm,
  'motor.protection.regen_i_max_a': _Route.mprm,
  'motor.protection.regen_vbus_start_v': _Route.mprm,
  'motor.protection.regen_vbus_stop_v': _Route.mprm,
  'motor.protection.regen_omega_min_rad_s': _Route.mprm,
  'hardware.current_sense.shunt_ohm': _Route.build,
  'hardware.current_sense.amp_gain': _Route.build,
  'hardware.current_sense.a_per_volt': _Route.ram,
  'hardware.current_sense.bias_v': _Route.build,
  'hardware.current_sense.invert': _Route.ram,
  'hardware.vbus_sense.divider_high_ohm': _Route.build,
  'hardware.vbus_sense.divider_low_ohm': _Route.build,
  'hardware.vbus_sense.v_per_volt': _Route.ram,
  'hardware.ntc.pullup_ohm': _Route.hwt1,
  'hardware.ntc.r25_ohm': _Route.nt25,
  'hardware.ntc.b_value_k': _Route.hwt1,
  'hardware.ntc.max_ohm': _Route.ram,
  'hardware.canid_dip.levels': _Route.build,
  'hardware.adc.sample_cycle': _Route.build,
  'hardware.adc.trigger_delay_ns': _Route.build,
  'hardware.inverter.pwm_freq_hz': _Route.build,
  'hardware.inverter.deadtime_ns': _Route.build,
  'hardware.inverter.deadtime_comp_ns': _Route.hwt1,
  'software.can.baudrate': _Route.sprm,
  'software.can.can_id': _Route.sprm,
  'software.can.rx_control_id': _Route.sprm,
  'software.can.tx_report_id': _Route.sprm,
  'software.fault.actions_enable': _Route.build,
  'software.fault.oc_trip_a': _Route.sprm,
  'software.fault.vbus_ov_v': _Route.sprm,
  'software.fault.vbus_uv_v': _Route.sprm,
  'software.fault.slow_debounce': _Route.sprm,
  'software.fault.adc_stall_ms': _Route.sprm,
  'software.fault.enc_err_delta': _Route.sprm,
  'software.control.motion_input.vel_ramp_rate': _Route.sprm,
  'software.control.motion_input.torque_ramp_rate': _Route.sprm,
  'software.control.current_loop.kd': _Route.pid,
  'software.control.speed_loop.kd': _Route.pid,
  'software.control.position_loop.ki': _Route.pid,
  'software.control.position_loop.kd': _Route.pid,
  'software.control.current_loop.kp': _Route.both,
  'software.control.current_loop.ki': _Route.both,
  'software.control.current_loop.bandwidth_rad_s': _Route.fcur,
  'software.control.current_loop.decoupling_en': _Route.sprm,
  'software.control.current_loop.output_delay_s': _Route.sprm,
  'software.control.speed_observer.enable': _Route.sprm,
  'software.control.speed_observer.bandwidth_rad_s': _Route.sprm,
  'software.control.speed_observer.max_speed_rad_s': _Route.sprm,
  'software.control.speed_loop.kp': _Route.pid,
  'software.control.speed_loop.ki': _Route.pid,
  'software.control.speed_loop.friction_coulomb_nm': _Route.sprm,
  'software.control.speed_loop.friction_viscous_nm_per_rad_s': _Route.sprm,
  'software.control.speed_loop.friction_smoothing_rad_s': _Route.sprm,
  'software.control.speed_loop.velocity_lpf_coeff': _Route.sprm,
  'software.control.position_loop.pos_gain': _Route.pid,
  'software.control.position_loop.input_filter_bandwidth': _Route.sprm,
  'software.control.position_loop.trajectory_vel_limit': _Route.sprm,
  'software.control.position_loop.trajectory_accel_limit': _Route.sprm,
  'software.control.position_loop.max_step_deg': _Route.sprm,
  'software.control.position_loop.max_travel_deg': _Route.sprm,
  'software.control.position_loop.travel_min_deg': _Route.sprm,
  'software.control.position_loop.travel_max_deg': _Route.sprm,
  'software.control.mit.enable': _Route.sprm,
  'software.control.mit.kp_max': _Route.sprm,
  'software.control.mit.kd_max': _Route.sprm,
  'software.control.mit.gain_ramp_rate': _Route.sprm,
  'software.control.mit.pos_err_max_deg': _Route.sprm,
  'software.control.mit.t_ff_max_ratio': _Route.sprm,
  'software.control.mit.can_format': _Route.sprm,
  'software.control.mit.friction_ff_en': _Route.sprm,
  'software.control.mit.inertia_ff_en': _Route.sprm,
  'software.fault.comm_timeout_ms': _Route.sprm,
  'software.control.limits.i_q_max_a': _Route.sprm,
  'software.control.limits.i_q_continuous_a': _Route.sprm,
  'software.control.limits.i_q_boost_time_s': _Route.sprm,
  'software.control.limits.i_q_boost_recover_time_s': _Route.sprm,
  'software.control.limits.i_q_boost_recover_ratio': _Route.sprm,
  'software.control.limits.duty_max': _Route.sprm,
  'software.control.limits.i_trip_a': _Route.sprm,
  'software.control.limits.foc_speed_max_rad_s': _Route.sprm,
  'software.control.limits.foc_speed_limit_gain': _Route.sprm,
  'software.control.limits.motion_iq_max_a': _Route.sprm,
  'software.control.limits.motion_speed_limit_rad_s': _Route.sprm,
  'software.control.limits.motion_speed_limit_gain': _Route.sprm,
  'software.motion.output_direction': _Route.sprm,
  'software.control.cogging.enable': _Route.sprm,
  'software.control.cogging.rotor_enable': _Route.sprm,
  'software.control.cogging.output_enable': _Route.sprm,
  'software.control.cogging.gain': _Route.sprm,
  'software.current_ff.r_en': _Route.sprm,
  'software.current_ff.wl_en': _Route.sprm,
  'software.current_ff.bemf_en': _Route.sprm,
  'software.storage': _Route.build,
};

const _off = <String>{
  'hardware.inverter.deadtime_comp_ns',
  'motor.encoder.direction',
  'motor.encoder.electrical_offset_rad',
  'motor.kt_nm_per_a',
  'motor.ls_h',
  'motor.pole_pairs',
  'motor.rs_ohm',
};

const _reference = <String>{
  'motor.ke_vs_per_rad',
  'motor.flux_linkage_wb',
  'motor.i_peak_2s_a',
  'motor.vbus_nom_v',
  'motor.rpm_max',
  'motor.torque_rated_nm',
  'motor.torque_peak_10s_nm',
  'motor.encoder.resolution_bits',
  'motor.encoder.rotor_ring_teeth',
  'motor.encoder.rotor_pinion_teeth',
  'motor.encoder.output_pinion_teeth',
  'motor.encoder.rotor_ratio',
};

String storageMode(int? value) => switch (value) {
  0 => 'keep',
  1 => 'reset',
  2 => 'override',
  _ => '未读到',
};

/// 固件回读的 storage 是参考值；设备没有报告 FCUR/FENC 有效位及 CAN 覆盖掩码。
class ParamPolicy {
  const ParamPolicy(this.retention, this.timing, this.reason);
  final Retention retention;
  final String timing;
  final String reason;
  bool get readOnly => retention == Retention.compiled;
  String get summary => '$timing · ${retention.label}';

  static ParamPolicy resolve(
    ParamMetaDto meta, {
    int? storage,
    int? firmware,
    int capabilities = 0,
    bool simulator = false,
  }) {
    final key = meta.name;
    final route = _routes[key];
    final timing = _timing(meta);
    ParamPolicy result(Retention kind, String reason) =>
        ParamPolicy(kind, timing, reason);
    if (simulator) {
      return result(Retention.unknown, 'TCP 模拟器的文件保存行为与驱动板 Flash 不同，不能验证掉电保持。');
    }
    if ((route == _Route.pid || route == _Route.both) &&
        (capabilities & 0x40) != 0) {
      if (storage == 1 || storage == 2) {
        return const ParamPolicy(
          Retention.compiled,
          'FOC OFF',
          '当前启动策略不允许保存 PID，请使用 keep 固件',
        );
      }
      return const ParamPolicy(
        Retention.saved,
        'FOC OFF',
        '与 CAN、终端共用一份 PID。按项保存，恢复基线时保留 FCUR 标定。',
      );
    }
    if (route == null) {
      return result(Retention.unknown, '此项不在已核对的保存清单中，写入应答不代表掉电保持。');
    }
    // 固件若明确把同名硬件参数改为 LIVE，允许临时写入；仍不推断可保存。
    if (route == _Route.build &&
        key.startsWith('hardware.') &&
        meta.apply == 0) {
      return const ParamPolicy(
        Retention.volatile,
        'LIVE',
        '此设备声明为 LIVE，但硬件域没有此项的持久化记录，断电后丢失。',
      );
    }
    if (route == _Route.build) {
      return result(
        Retention.compiled,
        key == 'software.storage' || key == 'software.fault.actions_enable'
            ? '启动策略由编译时配置决定。请改 G6618_cfg.yaml 并重新构建固件，在线修改不能改变启动策略。'
            : '硬件域不保存此项，重启前的 RAM 改动无法用于下次初始化。请修改固件配置并重新构建。',
      );
    }
    if (route == _Route.hwt1) {
      if ((capabilities & 0x10) == 0) {
        return result(
          Retention.volatile,
          '设备未声明 HWT1 保存能力，按仅 RAM 处理，断电后丢失。升级至支持 HWT1 的固件后重新写入。',
        );
      }
      final usage = key == 'hardware.inverter.deadtime_comp_ns'
          ? '补偿在下次 FOC 使能时重载，不改变 PWM 硬件死区。'
          : 'NTC0 和 NTC1 共用此参数。';
      return result(
        Retention.saved,
        '停机提交后保存至独立记录 HWT1，不受 software.storage 影响。恢复出厂值会清除此项覆盖。$usage',
      );
    }
    if (route == _Route.ram) {
      return result(Retention.volatile, '只更新本次上电的 RAM，断电后丢失。COMMIT 不保存该项。');
    }
    if (route == _Route.nt25) {
      // 旧固件 R25 的最小值为 0，且没有 NT25。版本号本身不是能力位。
      if (meta.min == 0 && meta.max > meta.min ||
          firmware != null && firmware > 0 && firmware < 313) {
        return result(
          Retention.volatile,
          '旧固件不保存 R25，断电后丢失。请升级到支持 NT25 的固件后重新写入。',
        );
      }
      if (meta.min != 1 || meta.max != 1000000) {
        return result(Retention.unknown, '无法确认 NT25 支持情况。请核对驱动板固件并断电回读。');
      }
      return result(
        Retention.nt25,
        '需支持 NT25 的固件（本项目构建 313 起）。旧版即使提交成功也只改 RAM；首次写入请断电回读。',
      );
    }
    final motor = key.startsWith('motor.');
    final slot = motor ? 'MPRM' : 'SPRM';
    final warning = switch (route) {
      _Route.fenc => '上电后有效的编码器标定 FENC 优先。修改零点或方向会清除标定确认位。',
      _Route.fcur => '上电后有效的电流辨识 FCUR 优先。',
      _Route.both => '有效的 FCUR 会覆盖启动值。CAN PID 覆盖中的增益不会写入 SPRM；已保存的匹配覆盖上电优先。',
      _Route.pid => 'CAN PID 覆盖中的增益不会写入 SPRM；已保存的匹配覆盖上电优先。',
      _ => '',
    };
    if (storage == 1 || (storage == 2 && !motor)) {
      return result(
        Retention.bypassed,
        storage == 1
            ? 'storage=reset：每次启动都会重置 MPRM 和 SPRM，并清除 FCUR；本次提交不保证保留。'
            : 'storage=override：仍可写入 SPRM，但此固件启动时不读取它。',
      );
    }
    if (warning.isNotEmpty) {
      return result(Retention.overrideRisk, '$warning 请断电后重新读取核实。');
    }
    if (storage != 0 && storage != 2) {
      return result(
        Retention.unknown,
        '未读到有效的 software.storage。可提交至 $slot，但不能确认启动时会加载。',
      );
    }
    final usage = switch (timing) {
      '仅参考' => '这是资料或派生字段，保存不代表会修改控制器或重新计算关联字段。',
      '预留' => '当前协议未使用这个字段，保存不会改变 CAN 帧。',
      '拨码优先' => '仅在拨码解码失败时作为节点号。',
      _ => '',
    };
    return result(Retention.saved, '提交成功后保存到 $slot，当前启动策略会加载。$usage');
  }

  static String _timing(ParamMetaDto meta) {
    final key = meta.name;
    if (_routes[key] == _Route.build) return '编译期';
    if (_reference.contains(key)) return '仅参考';
    if (_off.contains(key) && meta.apply != 0) return 'FOC OFF';
    return switch (key) {
      'software.can.can_id' => '拨码优先',
      'software.can.rx_control_id' ||
      'software.can.tx_report_id' ||
      'software.control.mit.can_format' => '预留',
      'software.control.current_loop.bandwidth_rad_s' => '辨识用',
      'motor.encoder.electrical_offset_valid' => '标定位',
      'software.control.current_loop.kp' ||
      'software.control.current_loop.ki' ||
      'software.control.speed_loop.kp' ||
      'software.control.speed_loop.ki' ||
      'software.control.speed_loop.friction_coulomb_nm' ||
      'software.control.speed_loop.friction_viscous_nm_per_rad_s' ||
      'software.control.position_loop.pos_gain' ||
      'software.control.position_loop.input_filter_bandwidth' => '提交重载',
      _ => switch (meta.apply) {
        0 => 'LIVE',
        1 => 'REBOOT',
        _ => '未确认',
      },
    };
  }
}

/// 汇总请求发出前的名单，而非成功后已清空的暂存表。
class WriteSummary {
  WriteSummary(Iterable<ParamPolicy> items) {
    for (final item in items) {
      counts.update(item.retention, (n) => n + 1, ifAbsent: () => 1);
    }
  }
  final counts = <Retention, int>{};
  bool get caution => counts.keys.any((k) => k != Retention.saved);
  String get breakdown => [
    for (final kind in Retention.values)
      if (counts.containsKey(kind)) '${kind.label} ${counts[kind]}',
  ].join(' · ');
  String get message => '已提交 · $breakdown';
}
