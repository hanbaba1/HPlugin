// H签名合并模块：给主程序注入 dylib 加载命令。
// 复用宿主已有的 ZSign Mach-O 引擎（AutoSign/ZSign），不引入第二套签名代码。
#import <Foundation/Foundation.h>
#include <set>
#include <string>
#include <vector>
using namespace std;
#include "macho.h"

extern "C" BOOL HSignInjectDylib(NSString *executablePath, NSString *dylibName, BOOL weakInject) {
    if (executablePath.length == 0 || dylibName.length == 0) return NO;
    std::string loadPath = std::string("@executable_path/Frameworks/") + dylibName.UTF8String;
    ZMachO macho;
    if (!macho.Init(executablePath.UTF8String)) return NO;
    BOOL ok = macho.InjectDylib(weakInject, loadPath.c_str()) ? YES : NO;
    macho.Free();
    return ok;
}
