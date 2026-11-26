#include "SMCBridge.h"
#include <stddef.h>
#include <string.h>

// AppleSMC 用户客户端的通信结构布局，字段偏移由下方静态断言检查。
typedef struct {
    uint32_t size;
    uint32_t type;
    uint8_t attributes;
} SMCKeyInfo;

typedef struct {
    uint32_t key;
    uint8_t version[6];
    uint8_t powerLimits[16];
    SMCKeyInfo info;
    uint8_t result;
    uint8_t status;
    uint8_t command;
    uint32_t argument;
    uint8_t bytes[32];
} SMCMessage;

_Static_assert(sizeof(SMCMessage) == 80, "Unexpected AppleSMC message size");
_Static_assert(offsetof(SMCMessage, info) == 28, "Unexpected AppleSMC key-info offset");
_Static_assert(offsetof(SMCMessage, bytes) == 48, "Unexpected AppleSMC payload offset");

enum { SMCSelect = 2, SMCRead = 5, SMCWrite = 6, SMCKeyInfoRead = 9 };

/// 打开内核端点，建立连接时不修改电源状态。
kern_return_t mag_smc_open(io_connect_t *connection) {
    io_service_t service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"));
    if (!service) return kIOReturnNotFound;
    kern_return_t status = IOServiceOpen(service, mach_task_self(), 0, connection);
    IOObjectRelease(service);
    return status;
}

/// 检查内核调用结果和 SMC 响应状态，两层成功后才使用返回数据。
static kern_return_t exchange(io_connect_t connection, const SMCMessage *request, SMCMessage *response) {
    size_t length = sizeof(*response);
    memset(response, 0, length);
    kern_return_t status = IOConnectCallStructMethod(connection, SMCSelect, request, sizeof(*request), response, &length);
    if (status != KERN_SUCCESS) return status;
    if (length != sizeof(*response)) return kIOReturnUnderrun;
    if (response->result == 0x84) return kIOReturnNotFound;
    return response->result == 0 ? KERN_SUCCESS : kIOReturnIOError;
}

/// 查询键的固件值宽后再构造读写请求，确保请求大小与固件定义一致。
static kern_return_t prepare(io_connect_t connection, uint32_t key, uint32_t size, SMCMessage *request) {
    SMCMessage query = { .key = key, .command = SMCKeyInfoRead };
    SMCMessage response;
    kern_return_t status = exchange(connection, &query, &response);
    if (status != KERN_SUCCESS) return status;
    if (size == 0 || size > sizeof(request->bytes) || response.info.size != size) return kIOReturnBadArgument;
    *request = (SMCMessage) { .key = key, .info = response.info };
    return KERN_SUCCESS;
}

/// 读取指定宽度的 SMC 值并复制到调用方提供的缓冲区。
kern_return_t mag_smc_read(io_connect_t connection, uint32_t key, uint8_t *bytes, uint32_t size) {
    SMCMessage request, response;
    kern_return_t status = prepare(connection, key, size, &request);
    if (status != KERN_SUCCESS) return status;
    request.command = SMCRead;
    status = exchange(connection, &request, &response);
    if (status == KERN_SUCCESS) memcpy(bytes, response.bytes, size);
    return status;
}

/// 将调用方的数据写入指定 SMC 键，写入前验证值宽。
kern_return_t mag_smc_write(io_connect_t connection, uint32_t key, const uint8_t *bytes, uint32_t size) {
    SMCMessage request, response;
    kern_return_t status = prepare(connection, key, size, &request);
    if (status != KERN_SUCCESS) return status;
    request.command = SMCWrite;
    memcpy(request.bytes, bytes, size);
    return exchange(connection, &request, &response);
}

#include <IOKit/IOMessage.h>
#include <IOKit/pwr_mgt/IOPMLib.h>

static io_connect_t systemPower;
static IONotificationPortRef powerPort;
static io_object_t powerNotifier;
static void (*sleepObserver)(bool);

/// 在助手处理暂停充电和灯色之后向系统确认可以进入睡眠。
static void powerMessage(void *context, io_service_t service, natural_t message, void *argument) {
    if (message == kIOMessageSystemWillSleep) sleepObserver(true);
    if (message == kIOMessageSystemHasPoweredOn) sleepObserver(false);
    if (message == kIOMessageCanSystemSleep || message == kIOMessageSystemWillSleep) {
        IOAllowPowerChange(systemPower, (long)argument);
    }
}

/// 注册覆盖助手进程生命周期的电源事件监听端口。
bool mag_observe_sleep(dispatch_queue_t queue, void (*callback)(bool)) {
    sleepObserver = callback;
    systemPower = IORegisterForSystemPower(NULL, &powerPort, powerMessage, &powerNotifier);
    if (!systemPower) return false;
    IONotificationPortSetDispatchQueue(powerPort, queue);
    return true;
}
