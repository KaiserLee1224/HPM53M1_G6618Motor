/**
 * @file    test_pid_settings.c
 * @brief   九项增益整体发布、掉电回读及出厂隔离测试
 * @author  Kaiser
 *
 * Copyright (c) 2026 Alliance HardwareGroup
 * SPDX-License-Identifier: BSD-3-Clause
 */
#include "app_pid.h"
#include "app_foc.h"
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

void test_pid_settings(void) {
    mock_intf_flash_reset();
    uint8_t* data = mock_pid_flash();
    const unsigned start = BOOT_SLOT_GAP_ADDR - BOOT_FLASH_BASE;
    memset(data, 0x33, start);
    memset(data+start+4096, 0x99, BOOT_FLASH_SIZE-start-4096);
    startup();
    app_pid_values_t base, actual;
    CHECK(app_pid_read(&base));
    CHECK(base.value[0]==.42f && base.value[3]==32.5f && base.value[6]==25);
    app_pid_values_t next = {{.7f, 950, .00001f, 30, 700, .001f, 20, 2, .1f}};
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
    CHECK(app_pid_factory_reset()==APP_PID_OK);
    mock_intf_flash_reset();
}
