# 独立 EACS 路径的研究总结

## 为什么尝试这条路径

普通恢复向导无法提供本案例所需的“保留旧系统，仅抹掉设置与数据”保证。设备已经可以进入自带 Nearby Recovery 环境，因此研究重点转向该环境的消息协议与本地抹掉处理，而不是向设备上传 ramdisk 或破解签名链。

本案例的目标环境来自 iPad mini（A17 Pro / iPad16,1 / j410ap）的 iPadOS 18.6.2（22G100）官方固件。分析对象是恢复环境中的 `nerd` 与 `mobile_obliterator`，以及运行实验的 Mac 自身的 `SetupKit`。本仓库不分发这些二进制。

## EACS=false 为什么不能单独否定后端路径

18.6.2 的 `beginTapToSetup:` 手动菜单配置直接用 `numberWithBool:0` 填入 `NeRDSupportsEACS`。分析中核对了汇编和 CFString 字节，而非只依赖反编译器输出。

公共 26.1 反编译文件也有相同写法：

- [固定提交：NeRDTapToManager.mm，配置 EACS=false](https://github.com/EthanArbuckle/iPhone18-3_26.1_23B85_Restore/blob/90aa0cfe59d9682b4265e1354c8b19ec3c7823ab/usr/libexec/nerd/NeRDTapToManager.mm#L1867)

仓库名里的 `iPhone18-3` 是设备标识，`26.1 / 23B85` 才是系统版本。这份公开文件用作定位和交叉参考，不能代替 18.6.2 目标固件的证据。

固定 false 表示该能力没有向普通客户端宣告；为什么关闭、关闭后所有环境的行为如何，仍然未知。只在继续核对命令处理、状态机和实际调用后，才将其视为实验候选。

## 18.6.2 服务端控制流

`NeRDTapToManager.handleOSRMessage:` 读取 `NeRDCommand`，将 `NeRDCommandEACS` 映射为命令 2，调用控制器回调；所观察的函数没有以 `supportsEACS` 拦截。`setupCompleted=false` 分支记录日志，但没有立即返回。因此“配置向导还没结束”不是禁止业务命令的安全屏障。

控制器回调把命令 2 转入 `setupCompletedDoEACS`，后者投递 `TriggerEACS`。状态表如下：

| 当前状态 | 事件 | 下一状态 | 动作 |
| --- | --- | --- | --- |
| StartingManualMode | TriggerEACS | EACS | ActionDoEACS |
| EACS | ProceedToNextUpdateStep | CleanupAndReboot | ActionCleanupAndReboot |
| EACS | ErrorGeneric | StartingManualMode | ActionInitializeManualMode |

状态表由 `initController` 构造。反编译器漏掉了部分栈槽赋值，分析使用 ARM64 汇编及实际 CFString 恢复 key/value 对应关系。关键范围为 `0x100009460–0x10000949c` 和 `0x100009558–0x100009584`；这些地址仅适用于本次分析的目标镜像。

`actionDoEACS:` 的核心行为可概括为以下分析性伪代码，非 Apple 原始源码：

```text
result = Mobile_Obliterate({type: MarkStart})
if result failed:
    report EACSFailed
    post ErrorGeneric
else:
    delete and sync boot-command
    if deletion failed:
        report EACSFailed
        post ErrorGeneric
    else:
        report EACSSuccess
        post ProceedToNextUpdateStep
```

成功回调在回送消息失败时也投递下一步事件；`CleanupAndReboot` 保存日志后调用重启。这里的 `ProceedToNextUpdateStep` 是共享事件名，**在 EACS 状态下其目标是重启，不是下载或安装系统**。独立动作内未观察到固件下载、版本选择或系统安装调用。

标记成功不等于完整擦除成功，也不能由某一函数没有下载调用，就证明所有可能的后续启动路径都不会产生其它行为。

## 配对与客户端约束

附近恢复广播的筛选条件为 Apple 厂商 ID `0x004c`、Nearby Action TLV `0x0f`、action `0x25`（37）。广播只用于发现候选，实际目标由操作者在设备屏幕上确认验证码。

客户端动态加载本机 SetupKit，建立正常临时配对。`setupType=1`，`skipWifi=YES`，关闭持久/条件持久/反向配对；覆盖添加步骤的入口，只接受一个 `SKStepBasicConfigClient`。发送应用消息的入口只接受 `osrEventID` 和精确字典 `{NeRDCommand: NeRDCommandEACS}`，重复发送被拒绝。

读取配置后要求 `NeRDIntentRecoveryMenu`。这很重要：目标固件的 setup-completion 逻辑只有在手动进入且现代客户端条件成立时等待业务命令；其它组合可能转入恢复。不能仅凭“客户端没有显式发 Recover”就推断任意配对都没有恢复副作用。

本机 `SKSetupBase` 注册事件只修改本地接收表；接收 block 的参数为 `(eventID, message, options)`。发送调用转发给既有的 SKConnection。私有 API 在其它 macOS 上可能改变，本原型未做跨版本 ABI 兼容。

## 实机验证结果及边界

1. 在目标 iPad 屏幕验证码验证下完成临时配对。
2. 实测配置：RecoveryMenu、Version 2、Messaging=true、OOB=true、EACS=false。
3. 仅发送一次 EACS，得到传输接受回调，随后收到 `NeRDStateEACSSuccess`。
4. 设备重启并显示苹果标志＋进度条。
5. 正常 lockdown 服务返回 `ProductVersion=18.6.2`、`BuildVersion=22G100`、`ProductType=iPad16,1`。
6. 设备显示“iPad Locked to Owner”，已退出启动循环，进入擦除后的激活阶段。没有绕过账户激活，也没有在该观察点确认进入桌面。

此案例支持该组合上的保版本原地抹掉。它不是所有固件/机型的通用结论，不构成降级、越狱或激活锁绕过方案，也没有证明原始故障的具体根因。

## 其它参考资料

- [Apple：使用附近设备恢复 iPhone 或 iPad](https://support.apple.com/en-us/121133)：公开功能及支持条件，未承诺保留旧系统。
- [Apple：Activation Lock](https://support.apple.com/en-us/108794)：擦除后的所有者激活要求。
- [18.2 RecoverDeviceUI 反编译](https://github.com/EthanArbuckle/iPhone17-1_18.2_22C152_Restore/blob/main/Applications/RecoverDeviceUI.app/RecoverDeviceUIExtensionRemoteViewController.m)：独立 EACS 消息格式的参考。
- [18.2 SKSetupClient 反编译](https://github.com/EthanArbuckle/iPhone17-1_18.2_22C152_Restore/blob/main/System/Library/PrivateFrameworks/SetupKit.framework/SKSetupClient.m)：配置步骤的定位参考。
- [Wireshark Bluetooth dissector](https://github.com/wireshark/wireshark/blob/master/epan/dissectors/packet-bluetooth.c)：广播结构的公开参考。

公开链接中的版本、平台和提交与目标固件可能不同。关键结论均应回到对应目标固件或明确的实机观察，不把参考仓库名称当作兼容性证明。
