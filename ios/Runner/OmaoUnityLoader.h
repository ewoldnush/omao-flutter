#import <Foundation/Foundation.h>
#include <mach-o/loader.h>

typedef struct mach_header_64 MachHeader;

#ifdef __cplusplus
extern "C" {
#endif

const MachHeader *OmaoUnityExecuteHeader(void);

// 把 Swift 端的诊断字符串通过 os_log 的 %{public}s 打出来（profile/release
// 下绕开 Swift NSLog 被 redact 成 <private> 的问题）。
void OmaoDiagLog(const char *cstr);

id OmaoUnityGetInstance(void);
BOOL OmaoUnityHasAppController(id framework);
void OmaoUnitySetExecuteHeader(id framework);
void OmaoUnitySetDataBundleId(id framework, const char *bundleId);
void OmaoUnityRegisterFrameworkListener(id framework, id listener);
void OmaoUnityUnregisterFrameworkListener(id framework, id listener);
void OmaoUnityRunEmbedded(id framework, int argc, char *argv[], NSDictionary *launchOptions);
void OmaoUnityPause(id framework, BOOL pause);
void OmaoUnityShowWindow(id framework);
id OmaoUnityGetWindow(id framework);
void OmaoUnityHideWindow(id framework);
void OmaoUnityUnloadApplication(id framework);
void OmaoUnitySendMessage(id framework, const char *goName, const char *functionName, const char *message);
BOOL OmaoUnityTrySendMessage(id framework, const char *goName, const char *functionName, const char *message);
BOOL OmaoUnityCanSendMessage(id framework);

// 在 UnityFramework bundle 加载后、Unity 运行前调用。
// 把 Runner 侧的 onUnityMessage / OmaoDiagLog 函数指针注册到 UnityFramework，
// 避免 Release 构建 strip 掉动态符号导致 dlsym 找不到。
void OmaoRegisterBridgeCallbacks(void);

#ifdef __cplusplus
}
#endif
