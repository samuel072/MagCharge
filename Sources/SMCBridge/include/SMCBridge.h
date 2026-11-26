#ifndef MAGCHARGE_SMC_BRIDGE_H
#define MAGCHARGE_SMC_BRIDGE_H

#include <IOKit/IOKitLib.h>
#include <stdint.h>
#include <stdbool.h>
#include <dispatch/dispatch.h>

/// 打开 AppleSMC 用户客户端，返回供后续读写使用的连接。
kern_return_t mag_smc_open(io_connect_t *connection);

/// 按照调用方指定的固定宽度读取一个 SMC 值。
kern_return_t mag_smc_read(io_connect_t connection, uint32_t key, uint8_t *bytes, uint32_t size);

/// 确认键支持指定宽度后写入一个固定大小的 SMC 值。
kern_return_t mag_smc_write(io_connect_t connection, uint32_t key, const uint8_t *bytes, uint32_t size);

/// 转发系统睡眠及唤醒事件，睡眠回调执行结束后向系统确认。
bool mag_observe_sleep(dispatch_queue_t queue, void (*callback)(bool sleeping));

#endif
