# Nearby Recovery EACS

通过 macOS 的私有 SetupKit 接口，向 iPad 的 Nearby Recovery 环境发送一次独立的 **Erase All Content and Settings（EACS，抹掉所有内容和设置）** 命令。

这是一次真实恢复实验整理出的研究原型：一台 iPad mini（A17 Pro，`iPad16,1`）在 iPadOS **18.6.2（22G100）** 上陷入启动循环，进入 Nearby Recovery 后执行 EACS，走完擦除进度条并进入所有者激活锁界面；重启后的正常 lockdown 服务仍返回 **18.6.2 / 22G100**。未观察到该案例后续完成激活、进入桌面的结果。

**该操作会删除设备数据。** 只有一个型号、一个系统版本的成功案例；它不是 Apple 支持的公开恢复工具，不能保证其它设备成功、保留版本或失败后仍可启动。程序不下载或上传固件，不发送 `NeRDCommandRecover`，不自动转入系统更新，也不能绕过配对验证或激活锁。

## 核心发现

手动恢复菜单的 `NeRDSupportsEACS=false` 在已分析固件中是固定写入的值，不是现场检查设备后算出的结果。与此同时，后台仍保留以下状态转换，命令处理函数没有按这个字段拒绝 EACS：

```text
NeRDCommandEACS
  → setupCompletedDoEACS
  → TriggerEACS
  → ActionDoEACS
  → Mobile_Obliterate(MarkStart)
  → 成功时清除 boot-command，回报 NeRDStateEACSSuccess
  → CleanupAndReboot
  → 原系统重启后执行擦除
```

最后一步由单次实机结果支持；前面的消息分派、标记及重启路径来自对应 18.6.2 官方固件的静态分析。`EACSSuccess` 本身只表示标记阶段成功，不能单凭它判断擦除完成。详见 [研究说明](docs/RESEARCH.md)。

## 仓库内容

| 文件 | 用途 |
| --- | --- |
| `src/nearby_eacs.m` | 单次独立抹掉客户端，核心代码 |
| `src/nearby_basicconfig.m` | 仅认证探测或读取恢复配置，拒绝发送业务命令 |
| `src/nearby_probe.m` | 观察并筛选 Nearby Recovery 蓝牙广播，不建立连接 |
| `resources/*.Info.plist` | 各程序独立的蓝牙权限用途说明 |
| [研究说明](docs/RESEARCH.md) | 状态机、证据边界、公共参考资料 |
| [隐私与分享](docs/PRIVACY.md) | 脱敏范围、运行时输出说明 |

仅包含自行编写的客户端代码与分析总结，不包含 Apple 固件、私有框架二进制、整份反编译代码、实机日志或照片。

## 构建和离线检查

需要 macOS、Xcode Command Line Tools，以及包含所需私有类和方法的系统 SetupKit。首次案例在 Apple Silicon Mac 上运行；未验证 Intel Mac、其它 macOS 版本或其它设备组合。

```sh
make
make check
```

`make check` 只做本机元数据检查和离线解析/过滤测试，不初始化扫描、不连接设备、不抹掉数据。可执行文件位于 `build/`，不会进入 Git。

## 现场流程

以下是破坏性实验的复现流程，仅适用于你拥有或有权管理、且接受数据全部丢失的设备。保版本是该案例的实测结果，不是对其它设备的保证。

1. 将目标设备接入电源，进入普通 Recovery 的电脑＋线缆画面。原案例在该画面**直接短按顶部按钮两次**进入了两台设备靠近的动画。该入口只在上述 mini/系统组合实测；不要把它当作所有机型的通用按键流程。
2. 辅助 iPhone/iPad 如果弹出“恢复附近的设备”，不要同时启动它的恢复向导。这里使用独立的 Mac 客户端。
3. 观察恢复广播：

   ```sh
   ./build/nearby_probe --scan --nerd --seconds 20
   ```

   输出中的 `identifier` 是**当前 Mac 观察到的 BLE UUID**，不是 UDID，可能随会话变化。广播候选和 RSSI 都不能证明所有权或唯一身份；有多个候选时应先隔离目标。程序不会自动选择设备。

4. 可先做不提交验证码的认证探测：

   ```sh
   ./build/nearby_basicconfig --ble-auth-probe '<BLE_UUID>'
   ```

   只有在你手中的目标设备显示验证码时才继续。该模式约 20 秒后断开，不提交验证码。也可以用 `--ble-basicconfig '<BLE_UUID>'`，在交互终端输入新验证码，只读取配置并断开。

5. 明确接受上述风险后，执行一次独立抹掉：

   ```sh
   ./build/nearby_eacs --execute-eacs '<BLE_UUID>' --ack-unsupported-erase
   ```

   用当前扫描结果替换占位符。终端会请求目标设备本轮显示的六位码；输入不回显。**认证成功且配置匹配后即发送抹掉命令，没有第二个确认界面。** 总超时为 120 秒。

6. 程序要求恢复配置严格匹配本案例的 `RecoveryMenu`、协议版本 `2`、Messaging/OOB 为 true、EACS 为 false。它只准备一个 BasicConfig step，跳过 Wi-Fi 凭据交换，关闭持久配对，只允许发送一次精确的 EACS 消息。
7. 收到 `NeRDStateEACSSuccess` 后，让设备自行完成进度条及重启。最终以设备进入初始设置、实际系统版本为准。若回报失败、断线或超时，停止并记录现象；**超时不代表没有执行命令，不要直接重试**。

本机高层 SetupKit 激活流程曾因无法取得 Wi-Fi SSID 而停止；此原型使用已分析的 `_activateBLEWithCompletion:` 路径，仍需正常的蓝牙权限与屏幕验证码。这不是权限绕过，也不提供安装私有 entitlement 或修改 TCC 的操作。

## 限制

- 调用了私有 API；即使 selector 检查通过，也不能保证其它系统的参数 ABI、行为和状态机相同。
- 程序严格限制自身发出的命令，不代表设备端绝对零副作用。配对和恢复服务可能记录日志或进行自身的清理工作。
- 这里只验证独立抹掉，不证明导致原启动循环的具体配置值或根因。
- 抹掉后可能显示“锁定至所有者”，仍需原绑定账户激活。此工具不涉及激活锁解除。
- 分享版保留实测客户端的执行逻辑，整理时只修改使用提示及为 EACS 配置独立用途说明；分享版仅做离线验证，没有再次执行抹掉。
