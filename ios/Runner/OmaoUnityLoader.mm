#import "OmaoUnityLoader.h"
#include <dlfcn.h>
#include <mach-o/dyld.h>
#import <os/log.h>
#import <objc/message.h>
#import <UIKit/UIKit.h>

// Apple 官方 Unity-as-a-Library 教程一直用 &_mh_execute_header，
// 但 Xcode 16 + iOS 26 SDK 下偶发 "Undefined symbol: __mh_execute_header"。
// _dyld_get_image_header(0) 必返主 executable 的 mach header，语义等价。
extern "C" const MachHeader *OmaoUnityExecuteHeader(void) {
  return (const MachHeader *)_dyld_get_image_header(0);
}

extern "C" id OmaoUnityGetInstance(void) {
  Class unityClass = NSClassFromString(@"UnityFramework");
  if (unityClass == Nil) return nil;
  SEL selector = NSSelectorFromString(@"getInstance");
  if (![unityClass respondsToSelector:selector]) return nil;
  return ((id (*)(Class, SEL))objc_msgSend)(unityClass, selector);
}

extern "C" BOOL OmaoUnityHasAppController(id framework) {
  if (framework == nil) return NO;
  SEL selector = NSSelectorFromString(@"appController");
  if (![framework respondsToSelector:selector]) return NO;
  id appController = ((id (*)(id, SEL))objc_msgSend)(framework, selector);
  return appController != nil;
}

extern "C" void OmaoUnitySetExecuteHeader(id framework) {
  if (framework == nil) return;
  SEL selector = NSSelectorFromString(@"setExecuteHeader:");
  if (![framework respondsToSelector:selector]) return;
  const MachHeader *header = OmaoUnityExecuteHeader();
  ((void (*)(id, SEL, const MachHeader *))objc_msgSend)(framework, selector, header);
}

extern "C" void OmaoUnitySetDataBundleId(id framework, const char *bundleId) {
  if (framework == nil) return;
  SEL selector = NSSelectorFromString(@"setDataBundleId:");
  if (![framework respondsToSelector:selector]) return;
  ((void (*)(id, SEL, const char *))objc_msgSend)(framework, selector, bundleId);
}

extern "C" void OmaoUnityRegisterFrameworkListener(id framework, id listener) {
  if (framework == nil || listener == nil) return;
  SEL selector = NSSelectorFromString(@"registerFrameworkListener:");
  if (![framework respondsToSelector:selector]) return;
  ((void (*)(id, SEL, id))objc_msgSend)(framework, selector, listener);
}

extern "C" void OmaoUnityUnregisterFrameworkListener(id framework, id listener) {
  if (framework == nil || listener == nil) return;
  SEL selector = NSSelectorFromString(@"unregisterFrameworkListener:");
  if (![framework respondsToSelector:selector]) return;
  ((void (*)(id, SEL, id))objc_msgSend)(framework, selector, listener);
}

extern "C" void OmaoUnityRunEmbedded(id framework, int argc, char *argv[], NSDictionary *launchOptions) {
  if (framework == nil) return;
  SEL selector = NSSelectorFromString(@"runEmbeddedWithArgc:argv:appLaunchOpts:");
  if (![framework respondsToSelector:selector]) return;
  ((void (*)(id, SEL, int, char **, NSDictionary *))objc_msgSend)(
      framework,
      selector,
      argc,
      argv,
      launchOptions);
}

extern "C" void OmaoUnityPause(id framework, BOOL pause) {
  if (framework == nil) return;
  SEL selector = NSSelectorFromString(@"pause:");
  if (![framework respondsToSelector:selector]) return;
  ((void (*)(id, SEL, BOOL))objc_msgSend)(framework, selector, pause);
}

extern "C" void OmaoUnityShowWindow(id framework) {
  if (framework == nil) return;
  SEL selector = NSSelectorFromString(@"showUnityWindow");
  if (![framework respondsToSelector:selector]) return;
  ((void (*)(id, SEL))objc_msgSend)(framework, selector);
}

extern "C" id OmaoUnityGetWindow(id framework) {
  if (framework == nil) return nil;
  SEL appControllerSelector = NSSelectorFromString(@"appController");
  if (![framework respondsToSelector:appControllerSelector]) return nil;
  id controller = ((id (*)(id, SEL))objc_msgSend)(framework, appControllerSelector);
  SEL windowSelector = NSSelectorFromString(@"window");
  if (controller == nil || ![controller respondsToSelector:windowSelector]) return nil;
  return ((id (*)(id, SEL))objc_msgSend)(controller, windowSelector);
}

extern "C" void OmaoUnityHideWindow(id framework) {
  if (framework == nil) return;
  SEL appControllerSelector = NSSelectorFromString(@"appController");
  if (![framework respondsToSelector:appControllerSelector]) return;
  id appController = ((id (*)(id, SEL))objc_msgSend)(framework, appControllerSelector);
  if (appController == nil) return;

  SEL windowSelector = NSSelectorFromString(@"window");
  if (![appController respondsToSelector:windowSelector]) return;
  UIWindow *window = ((UIWindow *(*)(id, SEL))objc_msgSend)(appController, windowSelector);
  window.hidden = YES;
}

extern "C" void OmaoUnityUnloadApplication(id framework) {
  if (framework == nil) return;
  SEL selector = NSSelectorFromString(@"unloadApplication");
  if (![framework respondsToSelector:selector]) return;
  ((void (*)(id, SEL))objc_msgSend)(framework, selector);
}

extern "C" void OmaoUnitySendMessage(
    id framework,
    const char *goName,
    const char *functionName,
    const char *message) {
  if (framework == nil) return;
  SEL selector = NSSelectorFromString(@"sendMessageToGOWithName:functionName:message:");
  if (![framework respondsToSelector:selector]) return;
  ((void (*)(id, SEL, const char *, const char *, const char *))objc_msgSend)(
      framework, selector, goName, functionName, message);
}

extern "C" BOOL OmaoUnityTrySendMessage(
    id framework,
    const char *goName,
    const char *functionName,
    const char *message) {
  if (!OmaoUnityCanSendMessage(framework) || goName == nullptr || functionName == nullptr || message == nullptr) return NO;
  SEL selector = NSSelectorFromString(@"sendMessageToGOWithName:functionName:message:");
  @try {
    ((void (*)(id, SEL, const char *, const char *, const char *))objc_msgSend)(
        framework,
        selector,
        goName,
        functionName,
        message);
    return YES;
  } @catch (NSException *exception) {
    return NO;
  }
}

extern "C" BOOL OmaoUnityCanSendMessage(id framework) {
  if (framework == nil) return NO;
  SEL selector = NSSelectorFromString(@"sendMessageToGOWithName:functionName:message:");
  return [framework respondsToSelector:selector];
}

// 用 os_log 的 %{public}s 把 cstr 打出来，profile/release 下不会被 redact。
// 同时追加写到 Documents/bridge_diag.log，作为 iOS 26 syslog 通道被封后
// 的兜底诊断路径 —— 落盘后用 AFC（pymobiledevice3 afc pull）就能拉出来读，
// 不需要 sudo / tunneld。
extern "C" __attribute__((visibility("default"), used))
void OmaoDiagLog(const char *cstr) {
  if (cstr == NULL) return;
  os_log(OS_LOG_DEFAULT, "%{public}s", cstr);

  static NSString *kDiagLogPath = nil;
  static dispatch_queue_t kDiagQueue = NULL;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    NSArray *paths = NSSearchPathForDirectoriesInDomains(
        NSDocumentDirectory, NSUserDomainMask, YES);
    NSString *docs = [paths firstObject];
    if (docs) {
      kDiagLogPath = [docs stringByAppendingPathComponent:@"bridge_diag.log"];
    }
    // 串行队列保证多线程下写文件不会交错。C entry 来自 Unity 线程，
    // Swift 的 OmaoDiagLog 调用来自 main，所以一定要序列化。
    kDiagQueue = dispatch_queue_create("com.omao.diag.log", DISPATCH_QUEUE_SERIAL);
  });

  if (!kDiagLogPath || !kDiagQueue) return;

  // 复制 cstr 到独立字符串，避免异步 block 引用到已释放的栈内存。
  NSString *body = [NSString stringWithUTF8String:cstr] ?: @"<non-utf8>";
  dispatch_async(kDiagQueue, ^{
    static NSDateFormatter *fmt;
    if (!fmt) {
      fmt = [[NSDateFormatter alloc] init];
      fmt.dateFormat = @"yyyy-MM-dd HH:mm:ss.SSS";
      fmt.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    }
    NSString *line = [NSString stringWithFormat:@"%@  %@\n",
                                                [fmt stringFromDate:[NSDate date]],
                                                body];
    NSData *data = [line dataUsingEncoding:NSUTF8StringEncoding];
    NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:kDiagLogPath];
    if (!fh) {
      [data writeToFile:kDiagLogPath atomically:NO];
    } else {
      @try {
        [fh seekToEndOfFile];
        [fh writeData:data];
      } @catch (NSException *e) {
        // 静默 —— 诊断日志写失败不能阻塞业务。
      }
      [fh closeFile];
    }
  });
}

// Swift @_cdecl — 编译期链接，不依赖 dlsym（Release strip 后 dlsym 找不到）。
extern "C" void onUnityMessage(const char *);

extern "C" void OmaoRegisterBridgeCallbacks(void) {
  typedef void (*RegisterFn)(void (*)(const char *), void (*)(const char *));
  void *regFn = dlsym(RTLD_DEFAULT, "OmaoUnityBridgeRegisterCallbacks");
  if (regFn != NULL) {
    ((RegisterFn)regFn)(onUnityMessage, OmaoDiagLog);
    os_log(OS_LOG_DEFAULT, "[OmaoUnityLoader] bridge callbacks registered");
  } else {
    os_log(OS_LOG_DEFAULT,
           "[OmaoUnityLoader] WARNING: OmaoUnityBridgeRegisterCallbacks not found in UnityFramework");
  }
}

// Build stamp：每次重编 OmaoUnityLoader.mm 时 __DATE__/__TIME__ 都会变（文件
// touch 一下就强制重编）。app 启动时打到 syslog 里，确认装的是新版本。
@interface OmaoBuildStamp : NSObject
@end
@implementation OmaoBuildStamp
+ (void)load {
  static const char *BUILD_TAG = "v13-register-bridge-callbacks";
  os_log(OS_LOG_DEFAULT,
         "[OmaoBuildStamp] tag=%{public}s built %{public}s %{public}s",
         BUILD_TAG, __DATE__, __TIME__);
}
@end
