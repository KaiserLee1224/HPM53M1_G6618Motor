/**
 * @file    test_pid_settings.c
 * @brief   九项增益整体发布、掉电回读及出厂隔离测试
 * @author  Kaiser
 *
 * Copyright (c) 2026 Alliance HardwareGroup
 * SPDX-License-Identifier: BSD-3-Clause
 */
#include "app_pid.h"
#include "app_hardware_params.h"
#include "app_motor_params.h"
#include "app_pid_store.h"
#include "app_can_pid.h"
#include "app_foc.h"
#include "app_foc_current.h"
#include "app_motion.h"
#include "app_software_params.h"
#include "intf_boot.h"
#include "test_util.h"
#include <string.h>

extern void mock_set_current_gains(float,float);
extern void mock_params_reset(void);
extern void mock_intf_flash_reset(void);
extern uint8_t* mock_pid_flash(void);
extern int g_pid_program_count, g_pid_read_fail, g_pid_write_fail;
extern int g_mock_inverter_enabled, g_mock_pid_gate_on;

/** @brief 模拟 SPRM 和 FCUR 恢复完成的出厂状态。 */
static void startup(void) {
    mock_params_reset();
    app_software_params_t* sw = app_software_params_mutable();
    sw->control.speed_loop.kp = 32.5f;
    sw->control.speed_loop.ki = 725;
    sw->control.position_loop.pos_gain = 25;
    mock_set_current_gains(0.42f, 500);
    app_foc_init();
    app_motion_init();
    app_pid_init();
}

/** @brief 真实协议层、控制缓存、Flash 串联（含周期回绕）。 */
static uint32_t s_cycle;
static uint32_t command(uint8_t op, uint8_t tid, uint8_t id, uint32_t data, uint8_t result) {
    uint8_t req[8]={op,tid,id,1}, ack[8];
    memcpy(req+4,&data,4);
    app_can_pid_request(req,8,++s_cycle,ack);
    CHECK(ack[0]==(op|128) && ack[1]==tid && ack[2]==id);
    CHECK(ack[3]==result);
    memcpy(&data,ack+4,4);
    return data;
}

/** @brief 节点 4：启动时桥带电不能记录基线；正常启动后停机可重新调参。 */
static void test_boot_and_stop(void) {
    g_mock_inverter_enabled = g_mock_pid_gate_on = 1;
    startup();
    app_can_pid_init(480000000U);
    g_mock_inverter_enabled = g_mock_pid_gate_on = 0;
    /* 晚到的失能不能把运行期缓存冒充出厂值；STATUS 要能区分启动失败。 */
    CHECK(command(0x0B, 4, 0, 0, 0) == (1UL << 19));
    command(1, 3, 0x20, 0, 7);
    command(8, 7, 0x20, 0, 7);
    command(2, 10, 0, 0x40, 6);

    startup();
    app_can_pid_init(480000000U);
    CHECK(app_pid_off());
    CHECK(command(0x0B, 4, 0, 0, 0) == 0);
    CHECK(command(0x0C, 5, 0, 0, 0) == 0x1FF);
    CHECK(command(1, 3, 0x20, 0, 0) == 0x42020000U); /* 速度 Kp = 32.5 */
    CHECK(app_foc_enable() == 0);
    CHECK(app_motion_stop() == 0);
    CHECK(app_foc_stop_pending());
    command(2, 9, 0, 0x40, 6);
    for (unsigned i = 0; i < 3000 && app_foc_stop_pending(); ++i) {
        app_foc_run_once();
    }
    CHECK(app_pid_off());
    CHECK(command(8, 7, 0x20, 0, 0) == 0x42020000U);
    int writes = g_pid_program_count;
    CHECK(command(2, 10, 0, 0x40, 0) == 0x40); /* 位 6 是位置 Kp */
    command(3, 10, 0x30, 0x41C00000U, 0);
    command(4, 10, 0, 0x40, 0);
    CHECK(command(1, 11, 0x30, 0, 0) == 0x41C00000U);
    CHECK(command(8, 11, 0x30, 0, 0) == 0x41C80000U);
    CHECK(command(1, 12, 0x20, 0, 0) == 0x42020000U);
    CHECK(g_pid_program_count == writes);
}

/** @brief 事务拒绝、预写、提交、幂等、恢复与所有 9 个映射。 */
static void test_protocol(void) {
    startup();
    app_can_pid_init(480000000U);
    const uint8_t key[9]={0x10,0x11,0x12,0x20,0x21,0x22,0x30,0x31,0x32};
    const float target[9]={.7f,950,.00001f,30,700,.001f,20,2,.1f};
    uint32_t words[9];
    memcpy(words,target,sizeof(words));
    uint8_t req[8]={2,1,0,1,1}, ack[8];
    app_can_pid_request(req,7,0,ack);
    CHECK(ack[3]==3);
    req[3]=2;
    app_can_pid_request(req,8,0,ack);
    CHECK(ack[3]==16);
    command(1,3,0x13,0,2);
    command(2,4,0,0x200,3);
    command(2,5,0,511,0);
    CHECK(app_foc_enable()!=0);
    command(3,6,0x10,words[0],9);
    command(3,5,0x10,0x7fc00000,4);
    command(3,5,0x10,0x7f800000,4);
    command(3,5,0x10,0xbf800000,5);
    for (unsigned i=0;i<9;i++) {
        CHECK(command(3,5,key[i],words[i],0)==words[i]);
        CHECK(command(6,5,key[i],0,0)==words[i]);
        CHECK(command(1,8,key[i],0,0)!=words[i]);
        if(i==0) {
            command(3,5,key[i],words[i],0);
            command(3,5,key[i],0x3f000000,15);
            CHECK(command(4,5,0,511,10)==510);
        }
    }
    CHECK(command(4,5,0,511,0)==511);
    CHECK(command(4,5,0,511,0)==511);
    for(unsigned i=0;i<9;i++) CHECK(command(1,8,key[i],0,0)==words[i]);
    command(7,9,0,0,3);
    command(7,9,0,0x45564153,0);
    int writes=g_pid_program_count;
    command(7,9,0,0x45564153,0);
    CHECK(writes==g_pid_program_count);
    startup();
    app_can_pid_init(480000000U);
    for(unsigned i=0;i<9;i++) CHECK(command(1,10,key[i],0,0)==words[i]);
    command(13,11,0,0,3);
    command(13,11,0,0x54434146,0);
    CHECK(command(1,12,0x12,0,0)==0);
    CHECK(command(1,12,0x10,0,0)==command(8,12,0x10,0,0));
    s_cycle=UINT32_MAX-100;
    command(2,13,0,1,0);
    s_cycle+=480000001U;
    app_can_pid_tick(s_cycle);
    CHECK(!app_pid_editing());
    command(4,13,0,1,11);
    command(2,14,0,1,0);
    command(3,14,0x10,words[0],0);
    CHECK(app_motion_gains(28,700,0,0)==0);
    command(4,14,0,1,15);
    command(2,15,0,1,0);
    command(5,15,0,0,0);
    CHECK(app_foc_enable()==0);
    command(2,16,0,1,6);
    command(3,16,0x10,words[0],6);
    command(4,16,0,1,6);
    command(7,16,0,0x45564153,6);
    command(13,16,0,0x54434146,6);
    command(1,16,0x10,0,0);
    mock_intf_flash_reset();
}

void test_pid_settings(void) {
    mock_intf_flash_reset();
    test_boot_and_stop();
    test_protocol();
    uint8_t* data = mock_pid_flash();
    const unsigned start = BOOT_SLOT_GAP_ADDR - BOOT_FLASH_BASE;
    memset(data, 0x33, start);
    memset(data+start+4096, 0x99, BOOT_FLASH_SIZE-start-4096);
    startup();
    app_pid_values_t base, actual;
    CHECK(app_pid_read(&base));
    CHECK(base.value[0]==.42f && base.value[3]==32.5f && base.value[6]==25);
    app_pid_values_t next = {{.7f, 950, .00001f, 30, 700, .001f, 20, 2, .1f}};
    g_mock_pid_gate_on=1;
    CHECK(app_pid_apply(&next,0x1ff)==APP_PID_LOCKED);
    CHECK(app_pid_factory_reset()==APP_PID_LOCKED);
    g_mock_pid_gate_on=0;
    g_mock_inverter_enabled=1;
    CHECK(app_pid_apply(&next,0x1ff)==APP_PID_LOCKED);
    g_mock_inverter_enabled=0;
    CHECK(app_pid_apply(&next, 0x1ff)==APP_PID_OK);
    CHECK(app_pid_read(&actual) && !memcmp(&actual,&next,sizeof(next)));
    CHECK(app_software_params_current()->control.speed_loop.kp==30);
    CHECK(app_software_params_current()->control.current_loop.kp==.7f);
    CHECK(app_software_params_current()->control.position_loop.pos_gain==20);
    CHECK(data[start]==0xff);
    CHECK(app_pid_save()==APP_PID_OK);
    int writes = g_pid_program_count;
    CHECK(app_pid_save()==APP_PID_OK && g_pid_program_count==writes);
    startup();
    CHECK(app_pid_read(&actual) && !memcmp(&actual,&next,sizeof(next)));
    next.value[8] = -1;
    CHECK(app_pid_apply(&next,0x100)==APP_PID_RANGE);
    CHECK(app_pid_read(&actual) && actual.value[8]==.1f);
    CHECK(app_foc_enable()==0);
    CHECK(app_pid_apply(&base,0x1ff)==APP_PID_LOCKED);
    CHECK(app_pid_save()==APP_PID_LOCKED && app_pid_factory_reset()==APP_PID_LOCKED);
    startup();
    g_pid_write_fail=1;
    CHECK(app_pid_factory_reset()==APP_PID_FLASH);
    CHECK(app_pid_read(&actual) && actual.value[3]==30);
    g_pid_write_fail=0;
    g_pid_read_fail=1;
    CHECK(app_pid_factory_reset()==APP_PID_FLASH);
    g_pid_read_fail=0;
    CHECK(app_pid_factory_reset()==APP_PID_OK);
    CHECK(app_pid_read(&actual) && !memcmp(&actual,&base,sizeof(base)));
    startup();
    CHECK(app_pid_read(&actual) && !memcmp(&actual,&base,sizeof(base)));
    for (int i=0;i<70;i++) {
        next.value[0]=.5f + .001f*i;
        CHECK(app_pid_apply(&next,1)==APP_PID_OK);
        CHECK(app_pid_save()==APP_PID_OK);
    }
    startup();
    CHECK(app_pid_read(&actual) && actual.value[0]==next.value[0] && actual.value[3]==32.5f);
    bool pristine=true;
    for(unsigned i=0;i<BOOT_FLASH_SIZE;i++){
        if ((i<start && data[i]!=0x33) || (i>=start+4096 && data[i]!=0x99)) pristine=false;
    }
    CHECK(pristine);
    /* 损坏最新记录不能发布坏增益，回到前一条完整记录。 */
    unsigned last = start;
    while (last+64<start+4096 && data[last+64]!=0xff) last+=64;
    data[last+60] ^= 1;
    startup();
    CHECK(app_pid_read(&actual) && actual.value[0]==.5f+.001f*68);
    /* 其它配置入口只改了单例但未同步控制器时拒绝保存。 */
    app_software_params_mutable()->control.speed_loop.ki = 124;
    CHECK(app_pid_save()==APP_PID_CONFLICT);
    startup();
    CHECK(app_pid_factory_reset()==APP_PID_OK);
    /* CAN 保存 → USB 旧快照被拒 → USB 保存后两端和重启都读新值。 */
    app_pid_view_t view;
    CHECK(app_pid_view(&view));
    next.value[3] = 40;
    CHECK(app_pid_apply(&next,8)==APP_PID_OK && app_pid_save()==APP_PID_OK);
    next.value[3] = 35;
    CHECK(app_pid_update(APP_PID_COMMIT,APP_PID_USB,&next,8,view.revision)==APP_PID_CONFLICT);
    CHECK(app_pid_view(&view) && view.active.value[3]==40);
    app_pid_set_editing(true);
    CHECK(app_pid_update(APP_PID_COMMIT,APP_PID_USB,&next,8,view.revision)==APP_PID_BUSY);
    app_pid_set_editing(false);
    g_pid_write_fail=1;
    CHECK(app_pid_update(APP_PID_COMMIT,APP_PID_USB,&next,8,view.revision)==APP_PID_FLASH);
    g_pid_write_fail=0;
    CHECK(app_pid_read(&actual) && actual.value[3]==40);
    CHECK(app_pid_update(APP_PID_COMMIT,APP_PID_USB,&next,8,view.revision)==APP_PID_OK);
    startup();
    app_can_pid_init(480000000U);
    CHECK(command(1,33,0x20,0,0)==0x420c0000U);
    CHECK(app_pid_view(&view) && view.saved.value[3]==35 && !view.dirty);
    CHECK(((view.sources>>9)&7)==APP_PID_USB);
    next.value[8]=.25f;
    CHECK(app_pid_apply(&next,256)==APP_PID_OK);
    CHECK(app_pid_update(APP_PID_COMMIT,APP_PID_YAML,&next,16,app_pid_revision())==APP_PID_OK);
    CHECK(app_pid_view(&view) && view.dirty==256 && view.saved.value[8]==0);
    CHECK(app_pid_update(APP_PID_REVERT,APP_PID_USB,NULL,256,view.revision)==APP_PID_OK);
    CHECK(app_pid_view(&view) && !view.dirty && view.active.value[8]==0);
    CHECK(app_pid_update(APP_PID_RESET,APP_PID_USB,NULL,8,view.revision)==APP_PID_OK);
    startup();
    CHECK(app_pid_view(&view) && view.saved.value[3]==32.5f && view.active.value[4]==700);
    /* 兼容原 PID1 记录及 CRC；显式 USB 提交后转成 PID2。 */
    mock_intf_flash_reset();
    startup();
    const app_motor_params_t* motor = app_motor_params_current();
    const float identity[] = {motor->rs_ohm, motor->ls_h, motor->kt_nm_per_a,
        motor->reducer_ratio, (float)motor->pole_pairs,
        (float)app_hardware_params_current()->inverter.pwm_freq_hz};
    app_pid_overlay_t record = {.mask = 9U, .gains = {[0]=.65f, [3]=37.5f}};
    record.profile = boot_crc32(identity,sizeof(identity)) ^ boot_crc32(&base,sizeof(base));
    CHECK(app_pid_store_write(&record)==0);
    startup();
    CHECK(app_pid_view(&view) && view.active.value[3]==37.5f && view.active.value[0]==.65f);
    CHECK(app_pid_update(APP_PID_COMMIT,APP_PID_USB,&next,8,view.revision)==APP_PID_OK);
    CHECK(app_pid_store_load(&record)==0 && record.version==2 && record.mask==9);
    CHECK(app_pid_update(APP_PID_APPLY,APP_PID_USB,&next,256,app_pid_revision())==APP_PID_OK);
    CHECK(app_pid_save()==APP_PID_OK);
    startup();
    CHECK(app_pid_view(&view) && view.active.value[8]==0 && view.active.value[3]==35);
    /* 仅电气模型改变：隔离旧电流覆盖，保持已保存的速度环。 */
    record.model ^= 1U;
    CHECK(app_pid_store_write(&record)==0);
    startup();
    CHECK(app_pid_view(&view) && view.invalid==1U && view.active.value[0]==.42f);
    CHECK(view.active.value[3]==35 && (view.status & (1UL<<19)));
    CHECK(app_pid_update(APP_PID_RESET,APP_PID_USB,NULL,7,view.revision)==APP_PID_OK);
    startup();
    CHECK(app_pid_view(&view) && !view.invalid && view.active.value[3]==35);
    CHECK(app_pid_apply(&next,1)==APP_PID_OK && app_pid_save()==APP_PID_OK);
    mock_set_current_gains(.42f,500);
    app_foc_current_init();
    CHECK(app_pid_rebase_current(true,false)==0);
    CHECK(app_pid_update(APP_PID_COMMIT,APP_PID_USB,&next,1,app_pid_revision())==APP_PID_CONFLICT);
    CHECK(app_pid_rebase_current(true,true)==0);
    CHECK(app_pid_store_load(&record)==0 && record.mask==8U);
    startup();
    CHECK(app_pid_view(&view) && view.active.value[3]==35 && view.active.value[0]==.42f);
    mock_intf_flash_reset();
}
