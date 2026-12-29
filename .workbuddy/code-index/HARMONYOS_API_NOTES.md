# 万弈坊 · HarmonyOS 官方 API 核对笔记

> 用途：供「9 处待闭环点」动代码前对照官方规范，避免凭记忆臆断 API 签名。
> 核对日期：2026-12-29；目标工程 API 23+（Stage 模型）；优先参考 HarmonyOS API 12/13/23 文档与 OpenHarmony docs 仓库。
> 约束：本笔记仅做调研，未修改 `entry/src` 下业务源码，未执行 git 命令。

---

## 1. UIAbility 跨设备接续（应用接续 / 跨端迁移）

### 1.1 官方签名与返回值语义

| 接口 | 官方签名 | 说明 |
| --- | --- | --- |
| `UIAbility.onContinue` | `onContinue(wantParam: Record<string, Object>): AbilityConstant.OnContinueResult` | 源端在迁移准备时保存数据；不实现则系统默认拒绝迁移。API 12+ 提供 async 版本 `async onContinue(wantParam: Record<string, Object \| undefined>): Promise<AbilityConstant.OnContinueResult>`，便于 `await` 分布式对象 `save()` 等异步落盘后再同意迁移。 |
| `UIAbility.onCreate` | `onCreate(want: Want, param: AbilityConstant.LaunchParam): void` | 目标端冷启动 / 多实例热启动时恢复。 |
| `UIAbility.onNewWant` | `onNewWant(want: Want, launchParams: AbilityConstant.LaunchParam): void` | 目标端单实例应用热启动时恢复。 |
| `UIAbility.onWindowStageRestore` | `onWindowStageRestore(windowStage: window.WindowStage): void` | 迁移启动在 `onCreate()`/`onNewWant()` 之后触发本回调，**不执行** `onWindowStageCreate()`；在 `onWindowStageCreate()` 做的必要初始化须在 `onWindowStageRestore()` 重复。 |
| `AbilityConstant.LaunchReason.CONTINUATION` | 枚举值 `3` | 目标端据此判定本次为接续启动。 |

`AbilityConstant.OnContinueResult` 枚举语义（`AGREE=0` / `REJECT=1` / `MISMATCH=2`）：

- `AGREE`：同意迁移；业务数据已写入 `wantParam`。
- `REJECT`：应用异常或业务上不允许迁移时直接拒绝。
- `MISMATCH`：**仅表示版本不匹配**（源端从 `wantParam.version` 读取对端应用版本号协商后返回），不是「没有数据可迁移」的返回值。

**务必注意**：若使用系统页面栈恢复，需在 `onCreate()`/`onNewWant()` **同步执行完成前**调用 `this.context.restoreWindowStage(new LocalStorage())`；放到异步回调中会导致迁移后页面加载失败。且系统自动恢复页面栈**仅支持 Router，暂不支持 Navigation**；使用 Navigation 时需设置 `wantParam[wantConstant.Params.SUPPORT_CONTINUE_PAGE_STACK_KEY] = false`，自行在 `want` 中携带路由信息并在对端手动跳转。

### 1.2 `module.json5` 配置与 `wantParam` 自定义 key 限制

- 必需：在 `abilities` 中为 `EntryAbility` 配置 `"continuable": true`（默认 `false`，未配置或被系统识别为不可迁移，对端不会显示接续图标）。**官方没有 `continuation`、`supportModes` 这两个 ability 标签**；相关可选标签为：
  - `"launchType": "standard"`（迁移当前只支持多实例应用，旧版文档明确要求；按需配置）；
  - `"continueType": ['continueType1']`（异 Ability 跨端迁移关联，仅第一个字段生效；可加 `_ContinueQuickStart` 后缀实现快速拉起对端）；
  - `"continueBundleName": [...]`（同开发者不同 BundleName 场景）；
  - 运行时可用 `this.context.setMissionContinueState(AbilityConstant.ContinueState.ACTIVE | INACTIVE)` 动态开关。
- `wantParam` 中**系统预置、不可复用**的 key：`version`（对端应用版本号）、`targetDevice`（对端 networkId）、`sessionId`（迁移流程被系统占用，分布式对象 sessionId 应另起如 `distributedSessionId`），以及 `wantConstant.Params.SUPPORT_CONTINUE_PAGE_STACK_KEY`。自定义 key 必须避开这些名字，否则会被系统覆盖。
- 数据体积：**`wantParam` 传输数据建议控制在 100KB 以下**；大对象/文件资产改用 `@kit.ArkData` 的 `distributedDataObject.DataObject`（`create` → `setSessionId` → `save(targetDevice)`，在 async `onContinue` 中 `await`）。使用分布式对象需申请 `ohos.permission.DISTRIBUTED_DATASYNC`（user_grant，运行时动态申请）。
- 双端条件：同一华为账号、WLAN+蓝牙开启、设置中开启「多设备协同 > 接续」、双端已安装应用并开启 `continuable`。

### 1.3 AppStorage 与持久化数据的推荐搭配

- `AppStorage` 仅是**本进程内存态**键值容器，不会自动跨设备同步；持久化文件（Preferences / files 沙箱）也是**本设备私有**，不会自动跟随迁移。
- 官方最佳实践：业务运行中把待迁移状态同步写入 `AppStorage`（供 `onContinue` 同步快速读取）→ `onContinue` 将其显式放入 `wantParam` 并返回 `AGREE` → 对端 `onCreate`/`onNewWant` 从 `want.parameters` 读取并 `AppStorage.setOrCreate(...)` → 页面层消费并重建状态；同时保留本地持久化用于常规冷启动和崩溃恢复。
- 大数据不要用 `wantParam` 硬塞：用 `wantParam` 传 sessionId/索引，真实数据走分布式数据对象。

### 1.4 本项目偏差与最小安全改法

**现状偏差**（`entry/src/main/ets/entryability/EntryAbility.ets:33,18,44`、`entry/src/main/module.json5:16-35`）：

1. `module.json5` 的 `EntryAbility` 未配置 `"continuable": true`，系统根本不会触发接续。
2. `onContinue()` 读取全工程无写入点的 `AppStorage.get('lastAutosaveRecord')` → 恒为 `undefined` → 恒返回 `MISMATCH`（语义也用错）。
3. `onCreate`/`onNewWant` 写入 `AppStorage` 的 `continueRecord` 无人消费；未判断 `launchParam.launchReason`；未实现 `onWindowStageRestore()`。

**最小安全改法**：

- `module.json5`：给 `EntryAbility` 增加 `"continuable": true`；Navigation 路由场景按需增加 `"launchType": "standard"`。
- 源端 `onContinue(wantParam)`：不要读未写入的 `AppStorage` 键。直接从当前会话取 `GameRecord`：
  - 优先 `ArchiveService.getInstance().flushAuto()` 后用 `SessionCarrier.get()` 拿到活动 VM，调用 `ArchiveService.getInstance().capture(vm)` → `JSON.stringify(record)`；或在 `ArchiveService` 新增公开方法读取 `current.json`（`RecordRepo.loadCurrent()` 已有）。
  - 校验 JSON 长度 `< 100 * 1024` 字节；写入 `wantParam[CONTINUE_KEY] = json`；有内容返回 `AGREE`，无活动对局返回 `REJECT`（不是 `MISMATCH`）。版本兼容时才用 `MISMATCH`。
  - 若 `capture` 需异步，改用 API 12+ `async onContinue(...): Promise<AbilityConstant.OnContinueResult>`。
- 对端 `onCreate` 与 `onNewWant` 抽取公共 `continueRestore(want, launchParam)`：仅当 `launchParam.launchReason === AbilityConstant.LaunchReason.CONTINUATION` 时读取 `want.parameters?.[CONTINUE_KEY]`，`AppStorage.setOrCreate('continueRecord', json)`；Navigation 页面栈不自动恢复，需在 `Index` 的 `aboutToAppear`（或 HomePage）检测 `continueRecord`，解析为 `GameRecord`（显式类型断言 + 字段校验），调用 `ArchiveService.getInstance().restore(record)` → `SessionCarrier.set(vm)` → `pathStack.pushPathByName('GamePage', vm)`，并清除该一次性键值。

原文链接：
- https://developer.huawei.com/consumer/cn/doc/best-practices/bpta-continue-cast
- https://developer.huawei.com/consumer/cn/doc/best-practices/bpta-application-continue-progess
- https://developer.huawei.com/consumer/cn/doc/best-practices/bpta-continue-data
- https://developer.huawei.com/consumer/cn/doc/harmonyos-references/js-apis-app-ability-abilityconstant
- https://developer.huawei.com/consumer/cn/doc/harmonyos-references-V2/js-apis-app-ability-uiability-0000001493584184-V2
- https://github.com/openharmony/docs/blob/f41b9345badd47c7ab0c263344cd7f4b5a549afb/zh-cn/application-dev/application-models/hop-cross-device-migration.md
- https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/module-configuration-file-V5

---

## 2. BackupExtensionAbility（系统备份恢复）

### 2.1 官方签名、导入与目录约定

- **导入模块（API 10+，推荐 Kit 写法）**：`import { BackupExtensionAbility, BundleVersion } from '@kit.CoreFileKit';`。项目当前使用的 `import BackupExtensionAbility from '@ohos.application.BackupExtensionAbility'` 属旧模块路径，建议改为 Kit 导入。
- 回调签名（官方 API 参考）：
  - `onBackup(): void` —— 数据备份准备阶段回调；官方示例写作 `async onBackup() { ... }`。
  - `onRestore(bundleVersion: BundleVersion): void` —— 备份数据迁移完成后回调，`BundleVersion { code: number; name: string }`；官方示例写作 `async onRestore(bundleVersion: BundleVersion) { ... }`。
  - API 12+ 另有 `onBackupEx(backupInfo: string): string | Promise<string>` / `onRestoreEx(bundleVersion, restoreInfo): string | Promise<string>`，与基础版互斥且**优先调用 Ex 版**（Ex 返回空串时才回退到基础版）。API 20+ 提供 `onRelease(scenario: number): Promise<void>`（1=备份、2=恢复，5 秒超时，用于清理临时文件）。
- **是否需要调用 `super`**：官方所有示例均**未调用** `super.onBackup()` / `super.onRestore()`；基类默认空实现，重写即可，无需 super。
- **异步注意**：《应用数据迁移适配指导》明确「`onRestore` 接口是同步接口，其内部所有的异步操作请进行同步等待」（即在 `async onRestore` 中 `await` 完所有操作后再返回）；单个应用最长迁移时间 15 分钟；`BackupExtensionAbility` 执行完后备份恢复框架会**清空备份恢复目录**，必须在回调结束前完成迁移。
- **备份目录约定**：
  - `BackupExtensionContext`（API 12+，`this.context`）**唯一属性 `backupDir: string`（只读）**：获取备份恢复时的**临时路径**，只允许在备份恢复过程中作为临时路径使用，不支持 el3/el4（仅 el1、el2，其他返回空值）。可通过 `this.context.area = contextConstant.AreaMode.EL2` 切换。
  - **不是 `${this.context.cacheDir}/backup`**。官方推荐通过 `backup_config.json` 声明备份范围，由框架自动完成拷贝与恢复：
    - `fullBackupOnly: false`（默认）：恢复时直接以 `/` 为根目录解压到应用沙箱原路径，同名文件覆盖，无需手写 `onRestore` 拷贝逻辑；
    - `fullBackupOnly: true`：恢复数据解压到临时目录 `this.context.backupDir + '/restore/data/storage/el2/base/...'`，须在 `onRestore` 中自行迁移到正式目录。
- **`module.json5` 声明**：`type: "backup"`、`exported: false`，`metadata` 必须是 `"name": "ohos.extension.backup"` + `"resource": "$profile:backup_config"`，并新增 `resources/base/profile/backup_config.json`：
  ```json
  {
    "allowToBackupRestore": true,
    "includes": [
      "data/storage/el2/base/preferences/",
      "data/storage/el2/base/files/"
    ],
    "excludes": [],
    "fullBackupOnly": false
  }
  ```
  `includes` 允许清单仅限 `data/storage/el{1,2,5}/...` 下的 `database/`、`base/files/`、`base/preferences/`、`distributedfiles/` 等，不支持 el3/el4；路径不超过 4095 字节，不支持 `../` 与软链接，需具备 DAC 的 r/x 权限。
- 附：`@ohos.file.fs.accessSync(path): boolean`（不存在返回 `false`、不抛异常），因此 `BackupExtension.ets` 中使用 `accessSync` 判断目录是合法的；`mkdirSync(path, recursion: boolean)`、`copyFileSync(src, dest, mode?)` 签名亦与项目用法一致。

### 2.2 本项目偏差与最小安全改法

**现状偏差**（`entry/src/main/ets/backup/BackupExtension.ets:17,22-64`、`entry/src/main/module.json5:37-50`、`resources/base/profile/` 目录）：

1. `metadata` 使用 `"value": "backupRestore"` 而非 `"resource": "$profile:backup_config"`，且工程中**不存在** `backup_config.json`，`allowToBackupRestore` 默认为 `false` → 系统备份不会真正执行。
2. 使用 `${this.context.cacheDir}/backup` 作为中转目录，非官方 `backupDir` 约定；`onRestore()` 缺少 `bundleVersion: BundleVersion` 参数；导入路径为旧模块。

**最小安全改法（推荐零拷贝方案）**：

- 新增 `entry/src/main/resources/base/profile/backup_config.json`：`allowToBackupRestore: true`，`includes` 指向 `data/storage/el2/base/preferences/`（设置）与 `data/storage/el2/base/files/`（含 `records/`，可按需 `excludes` 排除临时文件），`fullBackupOnly: false`。
- `module.json5` 的 `metadata` 改为 `[{ "name": "ohos.extension.backup", "resource": "$profile:backup_config" }]`。
- `BackupExtension.ets` 改为仅记录日志的空实现（`import { BackupExtensionAbility, BundleVersion } from '@kit.CoreFileKit';`；`async onBackup(): Promise<void> {}`；`async onRestore(bundleVersion: BundleVersion): Promise<void> {}`），由系统按 `backup_config.json` 自动备份/恢复，避免手工拷贝 `cacheDir/backup` 造成的权限与清理风险。若确需自定义合并，则设 `fullBackupOnly: true` 并改用 `this.context.backupDir` 在 `onRestore` 中同步等待拷贝完成后返回。

原文链接：
- https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/app-file-backup-extension
- https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/app-data-migration-adaptation
- https://developer.huawei.com/consumer/en/doc/harmonyos-references/js-apis-application-backupextensionability/
- https://gitee.com/openharmony/docs/blob/master/zh-cn/application-dev/reference/apis-core-file-kit/js-apis-application-backupExtensionAbility.md
- https://gitee.com/openharmony/docs/blob/master/zh-cn/application-dev/reference/apis-core-file-kit/js-apis-file-backupextensioncontext.md
- https://gitee.com/openharmony/docs/blob/master/zh-cn/application-dev/reference/apis-core-file-kit/js-apis-file-fs.md

---

## 3. `@ohos.data.preferences`（`@kit.ArkData`）

### 3.1 官方 Promise 签名与缓存机制

导入：`import { preferences } from '@kit.ArkData';`（或兼容旧写法 `import preferences from '@ohos.data.preferences';`，项目使用后者可编译）。

| 接口 | Promise 形式签名 |
| --- | --- |
| 获取实例 | `preferences.getPreferences(context: Context, name: string): Promise<Preferences>`；API 10+ `getPreferences(context: Context, options: Options): Promise<Preferences>`（`Options { name: string; dataGroupId?: string \| null \| undefined; storageType?: StorageType \| null \| undefined }`） |
| 写入缓存 | `put(key: string, value: ValueType): Promise<void>` |
| 读取缓存 | `get(key: string, defValue: ValueType): Promise<ValueType>` |
| 落盘 | `flush(): Promise<void>` |

- **缓存机制**：`put`/`get` 操作的都是**内存中的 Preferences 实例**（`getPreferences` 首次从持久化文件加载后会通过静态容器缓存该实例，后续调用直接返回缓存实例，不会再读文件）。默认 XML 存储模式下 `put` **只写内存**，必须 `flush()` 才落盘（FAQ 明确指出不 flush 会导致重启后数据丢失）；API 18+ 可选 GSKV 模式（`StorageType.GSKV = 1`），数据实时落盘无需 `flush`。
- 约束：`name` 长度 1~255 字节且不含 `/`；key 非空且 ≤1024 字节；value ≤16MB；非 UTF-8 字符串必须用 `Uint8Array` 存储；同 key `put` 覆盖；首选项**不支持多进程并发**（有文件损坏/数据丢失风险）；`removePreferencesFromCache` 后旧实例不可继续使用；GSKV 模式进程退出时建议调用一次 `removePreferencesFromCache` 刷缓存页。
- `flush` 在数据未修改或与缓存一致时不会刷新文件。

### 3.2 本项目核对结论

`entry/src/main/ets/data/SettingsStore.ets:69,89-90` 的 `getPreferences` → `put` → `flush` 异步用法**符合官方规范**，单例缓存 + `merge()` 显式字段合并也避开了 `Object.assign`。需注意 `entry/src/main/ets/pages/Index.ets:22` 调用 `SettingsStore.getInstance().load(ctx)` 未 `await`，若首屏组件在 `load` 完成前读取 `get()`，会拿到 `DEFAULT_SETTINGS`（默认值 1200ms 等）。建议把 `aboutToAppear` 改为 `async` 并 `await load(ctx)` 后再渲染/进入首页，或在 `load` 完成后再触发路由。

原文链接：
- https://gitee.com/openharmony/docs/blob/master/zh-cn/application-dev/reference/apis-arkdata/js-apis-data-preferences.md
- https://developer.huawei.com/consumer/cn/doc/HarmonyOS-Guides/data-persistence-by-preferences
- https://developer.huawei.com/consumer/cn/doc/harmonyos-faqs/faqs-local-database-management-28-V5

---

## 4. `@ohos.net.socket`（`@kit.NetworkKit`）

### 4.1 官方签名与权限

导入：`import { socket, connection } from '@kit.NetworkKit';`；模块首批 API 7，`SocketMessageInfo` 为 API 11+，`NetAddress.address` 为 API 11+。

| 接口 | 官方签名（Promise / Callback） | 权限 |
| --- | --- | --- |
| `TCPSocketServer.listen` | `listen(address: NetAddress): Promise<void>` / `listen(address: NetAddress, callback: AsyncCallback<void>): void` | `ohos.permission.INTERNET` |
| `TCPSocketServer.on('connect')` | `on(type: 'connect', callback: Callback<TCPSocketConnection>): void` | — |
| `TCPSocket.connect` | `connect(options: TCPConnectOptions): Promise<void>` / `connect(options: TCPConnectOptions, callback: AsyncCallback<void>): void` | `ohos.permission.INTERNET` |
| `UDPSocket.bind` | `bind(address: NetAddress): Promise<void>` / `bind(address: NetAddress, callback: AsyncCallback<void>): void` | `ohos.permission.INTERNET` |
| `UDPSocket.setExtraOptions` | `setExtraOptions(options: UDPExtraOptions): Promise<void>` / `setExtraOptions(options: UDPExtraOptions, callback: AsyncCallback<void>): void` | `ohos.permission.INTERNET` |
| `on('message')` | `on(type: 'message', callback: Callback<SocketMessageInfo>): void`；`SocketMessageInfo { message: ArrayBuffer; remoteInfo: SocketRemoteInfo }` | — |

类型定义：

- `NetAddress { address: string; port: number; family: number }`：`port` 范围 `0~65535`（0 由系统随机分配）；`family`：`1`=IPv4（默认），`2`=IPv6（须显式指定），`3`=Domain（18+，仅 `TCPSocket.connect` / `TLSSocket.connect`）。
- `TCPConnectOptions { address: NetAddress; timeout?: number; proxy?: ProxyOptions (18+) }`：`timeout` 单位 ms，默认 `5000`；调用 `connect` 前**可以不调用** `bind`，由系统自动绑定。
- `UDPExtraOptions`（继承自 `ExtraOptionsBase`）含 `broadcast?: boolean`，`true` 表示允许发送广播，默认 `false`。**约束：`setExtraOptions` 必须在 `bind` 成功后调用**；`send` 也须先 `bind`。
- 权限区分：`socket` 全部接口只需 `ohos.permission.INTERNET`；`GET_NETWORK_INFO` 是 `connection.getDefaultNet()` / `connection.getConnectionProperties()`（项目 `GameSessionVM.getLocalIp()` 使用）所需，两者均属 `system_grant` 非敏感权限。因此 `module.json5:51-58` 两项权限**都需要但对应不同 API**，无需 `DISTRIBUTED_DATASYNC`（除非启用跨设备分布式数据对象）。
- 线程与后前台：官方文档建议网络操作放在 **Worker / taskpool**，避免 UI 线程卡顿；`UDPSocket.send` / `TCPSocket.send` 明确标注为耗时操作。应用退后台后 Socket 可能断开，回前台通信失败时需按错误码重建 Socket。
- 广播实机坑：官方 FAQ「如何限制 UDPSocket 通过特定网络发送广播」指出，向 `255.255.255.255` 发送前除 `setExtraOptions({ broadcast: true })` 外，建议用 `connection.getAllNets` + `getNetCapabilitiesSync` 找到 WLAN 的 `NetHandle`，调用 `connection.bindSocket(udp, netHandle)` 绑定到 Wi-Fi，避免走蜂窝/默认网络导致 `Permission denied`。

### 4.2 本项目核对结论

`entry/src/main/ets/data/LanTransport.ets` 中 `bind` → `setExtraOptions({ broadcast: true })` → `send` 的顺序、IPv4 `family: 1`、`SocketMessageInfo` 回调类型、TCP `connect({ address, timeout: 5000 })` 与 `TCPSocketServer.listen({ address, port, family })` 参数均**符合官方签名**。改进注意：

1. `on('message')` / `on('connect')` 在 `await bind/connect/listen` 之后才注册，存在极短丢消息窗口；建议先注册监听再 `await`。
2. 缺少 `on('error')`、`off(...)` 取消订阅与 `connection.bindSocket` 绑定到 Wi-Fi，周期性 `setInterval` 广播在 UI 线程执行；真机广播失败时按上述 FAQ 排查。
3. `LanTransport.ets:10` 注释提到 `DISTRIBUTED_DATASYNC`（同账号分布式可选），纯 TCP/UDP 局域网发现并不需要该权限。

原文链接：
- https://gitee.com/openharmony/docs/blob/master/zh-cn/application-dev/reference/apis-network-kit/js-apis-socket.md
- https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/socket-connection
- https://developer.huawei.com/consumer/en/doc/harmonyos-guides/socket-connection-V13
- https://developer.huawei.com/consumer/cn/doc/harmonyos-faqs/faqs-network-70
- https://github.com/endlessc/harmonyos-skills/blob/master/harmonyos/references/harmonyos-faqs/faqs-network-96.md

---

## 5. ArkTS 严格模式

| 主题 | 官方规则与结论 |
| --- | --- |
| class 静态字段 / 静态块 | 允许静态字段但须显式类型与初始化（如 `private static instance: SettingsStore \| null = null`）；`arkts-no-multiple-static-blocks`（10605016）：一个类只允许一个 `static {}`；`arkts-no-standalone-this`（10605093）：`this` 只能在实例方法中使用，**静态方法/普通函数中不能用 `this`**，静态成员须用 `ClassName.member` 显式访问。静态可变字段语法合法，但会破坏纯函数性（见第 7 节 #3）。 |
| 泛型接口 `GameRules<S extends BaseGameState>` | 泛型与 `extends` 约束受支持；禁止条件类型 `arkts-no-conditional-types`（10605022，含 `infer`）、映射类型 `arkts-no-mapped-types`（10605083）、交叉类型 `arkts-no-intersection-types`（10605019）；仅支持 `Partial` / `Required` / `Readonly` / `Record` 四个工具类型（`arkts-no-utility-types`，10605138）；`arkts-no-structural-typing`（10605030）不支持结构化类型；`arkts-no-inferred-generic-params`（10605034）禁止仅凭返回类型推断泛型实参，不能从参数推断时须显式写类型实参。 |
| `Object.assign` | `arkts-limited-stdlib`（10605144）明确禁用 `Object.assign`（以及 `Object.create`、`Object.defineProperty`、`Object.freeze`、`eval` 等动态接口）。改为显式逐字段赋值或带参构造函数/工厂函数；本项目 `SettingsStore.merge()` 已用显式字段赋值，合规。 |
| `JSON.parse` 与类型断言 | `arkts-no-any-unknown`（10605008）禁用 `any`/`unknown`；`arkts-as-casts`（10605053）规定 `as` 是唯一类型转换语法（不支持 `<T>x`），错误断言在运行时可能抛 `ClassCastException`；`arkts-no-untyped-obj-literals`（10605038）要求对象字面量对应显式类/接口，且不得用 `any`/`Object` 类型接收匿名字面量。`JSON.parse()` 结果必须显式标注目标类型（如 `const parsed: SettingsPatch = JSON.parse(raw) as SettingsPatch;`），且**禁止 `as unknown as X` 双断言链**（`unknown` 违规）；解析外部输入（如 `wantParam`）应校验关键字段存在与类型后再使用。 |
| `import type` | 支持且推荐用于纯类型导入，编译后消除类型符号引用，避免「The re-export name 'xx' need to be marked as type」告警及运行时找不到类型符号；本项目 `IGameRules.ets`、`GameRecord.ets`、`LanTransport.ets` 已大量使用，合规。补充规则：`arkts-no-misplaced-imports`（10605150）要求除动态 `import()` 外所有 import 置于其他语句之前；`.d.ets` 优先于 `.d.ts`。 |
| `@Observed` / `@ObjectLink` / `@Watch`（状态管理 V1） | `@Observed` 须放在 class 定义前且需 `new` 创建实例；它会改变 class 原型链，不建议与其他类装饰器同用；嵌套类/数组项也须各自 `@Observed` 才能观察深层变化。`@ObjectLink` API 19 前**必须为 `@Observed` 装饰的 class 实例**并显式指定类型（API 19+ 可用 class/interface/内置类型初始化，但观察嵌套仍需 `@Observed` 或 `makeV1Observed`），不能在 `@Entry` 组件中使用（项目在非 `@Entry` 的 `GameContent` 使用，合规）；`@ObjectLink` 变量本身只读（不可整体赋值），允许修改其属性，双向同步，禁止设初始值。`@Watch`：参数为必填字符串常量且必须是同组件内声明的方法名，只能装饰状态变量（不能装饰常规变量），初始化不触发（严格相等 `===` 判断），同步执行，禁止在回调中改同一状态变量以免死循环，不建议 `async/await` 或耗时运算，仅能观察一层变化（深层需 V2 的 `@ObservedV2`/`@Trace`/`@Monitor`，V1/V2 不可混用）。 |

原文链接：
- https://gitee.com/openharmony/docs/blob/master/zh-cn/application-dev/quick-start/typescript-to-arkts-migration-guide.md
- https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/typescript-to-arkts-migration-guide-V14
- https://developer.huawei.com/consumer/cn/doc/HarmonyOS-Guides/arkts-more-cases
- https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/arkts-language-guide-module-system
- https://developer.huawei.com/consumer/cn/doc/harmonyos-faqs-V2/faq-compiling-and-building-0000001233028585-V2
- https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/arkts-observed-and-objectlink
- https://developer.huawei.com/consumer/cn/doc/HarmonyOS-Guides/arkts-watch
- https://developer.huawei.com/consumer/cn/doc/HarmonyOS-Guides/arkts-new-monitor

---

## 6. `CanvasRenderingContext2D`

首批 API 8；推荐与 `Canvas` 组件封装在同一自定义组件以保持生命周期一致。

| 方法 | 官方签名 |
| --- | --- |
| `save` / `restore` | `save(): void` / `restore(): void`（成对使用，恢复变换与样式状态） |
| `translate` | `translate(x: number, y: number): void`（移动坐标系原点） |
| `scale` | `scale(x: number, y: number): void` |
| `clip` | `clip(fillRule?: CanvasFillRule): void`、`clip(path: Path2D, fillRule?: CanvasFillRule): void`（`CanvasFillRule` 为 `'nonzero' \| 'evenodd'`） |
| `createRadialGradient` | `createRadialGradient(x0: number, y0: number, r0: number, x1: number, y1: number, r1: number): CanvasGradient`，需 `addColorStop(offset, color)` 后赋给 `fillStyle` |
| `fillText` | `fillText(text: string, x: number, y: number, maxWidth?: number): void`（默认单位 vp；`text` 为 `undefined`/`null` 或坐标为 `NaN`/`Infinity` 时不绘制） |

**性能与可用性注意**：

1. 绘制指令进入 Canvas 组件指令队列，仅在当前帧进入渲染阶段且 Canvas **可见**时执行；不可见时频繁调用会导致指令堆积、内存膨胀，应按可见性停绘（官方示例用 `setOnVisibleAreaApproximateChange`）。
2. Canvas 宽或高超过 **8000px** 转为 CPU 渲染，性能显著下降，超大画布建议自定义渲染节点 `RenderNode`。
3. 图形变换接口（`rotate`/`scale`/`transform`/`setTransform`/`translate`）与 `getPixelMap`/`getImageData`/`toDataURL` **在不同帧执行时**，后者生成的图像不含该变换效果。
4. `beginPath`/`moveTo`/`lineTo`/`closePath`/`arc`/`rect` 等路径接口只对 `CanvasRenderingContext2D` 自身路径生效，不能作用于 `Path2D` 或 `OffscreenCanvasRenderingContext2D` 中设置的路径。
5. 静态棋盘底色/木纹可放 `OffscreenCanvas` 离屏绘制后 `transferFromImageBitmap`，减少每帧重复渐变构造。

**本项目核对**：`view/board/BoardView.ets:335-366` 的 `save()` → `clip()` → `translate()` → `scale()` → `translate()` → `restore()` 配对与 `createRadialGradient`、`fillText` 用法均合规；主要风险是每颗棋子每帧新建径向渐变与隐藏页面持续重绘，可按上述 1/5 优化，不涉及 API 签名错误。

原文链接：
- https://developer.huawei.com/consumer/cn/doc/harmonyos-references/ts-canvasrenderingcontext2d
- https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/arkts-drawing-customization-on-canvas
- https://developer.huawei.com/consumer/en/doc/harmonyos-references-V2/ts-canvasrenderingcontext2d-0000001478181441-V2

---

## 7. 9 处待闭环点：按官方规范的最小安全改法

| # | 位置 | 最小安全改法 |
| --- | --- | --- |
| 1 | `entryability/EntryAbility.ets:33,18`、`module.json5` | 见 1.4：`continuable: true` + 从当前 `GameRecord` 序列化写入 `wantParam` + 对端按 `CONTINUATION` 恢复并消费 `continueRecord`。 |
| 2 | `core/record/MoveRecorder.ets`、`UndoManager.ets`、`core/replay/ReplayEngine.ets` | 三工具类与 VM 四栈重复；最小改动是先保持 VM 为唯一真相源，仅把纯函数计算（如 `UndoManager` 配额判定、`ReplayEngine.buildStates`）接入 VM，不改动 `@Observed` 状态字段声明。 |
| 3 | `core/rules/gomoku/GomokuRules.ets:174-178` | `forbiddenEnabledStatic` 静态可变量破坏 `applyMove` 纯函数语义；改为从 `GameConfig.forbiddenEnabled` 读取并传入规则实例（或构造时注入），删除进程级静态字段，避免多局/复盘串味。 |
| 4 | `view/pages/GamePage.ets:115-124` | 见下方 7.3：`startAutoPlay()` 读取 `SettingsStore.getInstance().get().replaySpeedMs`。 |
| 5 | `core/net/LanMatch.ets:218-223` | 见下方 7.2：主机保留状态栈、真正回滚并广播权威状态。 |
| 6 | `core/net/LanMatch.ets:148-156` | `allocateSeat()` 满员时返回 `-1`（而不是 `next`），与 `handleMessage` 中 `if (seat < 0) return;` 的既有判断一致；可在拒绝时通过 `REJECT` 或状态提示告知客机。 |
| 7 | `core/net/LanMatch.ets:240-244,374-377` | 认输/终局的 `GameStatus` 按 `this.config.gameType` 映射：中国象棋用 `RED_WIN`/`BLACK_WIN`（按认输座位），国际象棋/五子棋用 `BLACK_WIN`/`WHITE_WIN`，多人跳棋按 `finishedOrder` 名次，而非固定黑白。 |
| 8 | `view/board/MinimapView.ets:222` | `draw()` 将 `this.vm.state` 替换为 `this.vm.getDisplayState()`，与 `BoardView` 复盘游标保持一致。 |
| 9 | `core/rules/checkers/CheckersRules.ets:244-253` | `winner >= 2` 时不再统一置 `DRAW`，按 `finishedOrder` 计算名次并保留领先方信息；UI 侧展示「第 N 名」。 |

### 7.1 跨设备接续：序列化当前 `GameRecord` 并在对端恢复（详细）

遵循「AppStorage 仅作进程内缓存、wantParam 作跨端载体、持久化文件作本地兜底」的官方搭配：

1. 源端 `onContinue(wantParam)`：
   - 先 `ArchiveService.getInstance().flushAuto()` 确保 300ms 防抖中的记录落盘；从 `SessionCarrier.get()`（或 `ArchiveService` 暴露的 `currentRecordJson()`/`loadCurrent()`）获取当前对局，调用 `ArchiveService.getInstance().capture(vm)` 得到 `GameRecord`。
   - `const json: string = JSON.stringify(record);`；若 `json.length >= 100 * 1024`，返回 `REJECT`（或改用 `distributedDataObject` 传大对象，API 12+ async `onContinue` + `await distributedObject.save(wantParam.targetDevice as string)`）。
   - `wantParam[CONTINUE_KEY] = json;`（自定义 key 避开 `version` / `targetDevice` / `sessionId`）；返回 `AbilityConstant.OnContinueResult.AGREE`。无活动对局返回 `REJECT`，不要误用 `MISMATCH`。
   - 同时 `AppStorage.setOrCreate('lastAutosaveRecord', json)`，使后续若仍想读缓存时不再命中不存在的 key。
2. 对端 `onCreate` 与 `onNewWant` 共用 `continueRestore(want, launchParam)`：
   - 仅当 `launchParam.launchReason === AbilityConstant.LaunchReason.CONTINUATION` 时处理；读取 `want.parameters?.[CONTINUE_KEY] as string | undefined`，经类型与必要字段校验后 `AppStorage.setOrCreate('continueRecord', json)`。
   - 若使用系统页面栈恢复，须在 `onCreate`/`onNewWant` 同步路径调用 `restoreWindowStage`；本项目为 Navigation，建议设置 `wantParam[wantConstant.Params.SUPPORT_CONTINUE_PAGE_STACK_KEY] = false` 并手动路由。
3. 消费侧（`Index.aboutToAppear` 或 `HomePage`）：读取并清除 `continueRecord`，`const parsed: GameRecord = JSON.parse(json) as GameRecord;`（显式类型断言 + 校验 `config`/`moves`/`schemaVersion`），`ArchiveService.getInstance().restore(parsed)` → `SessionCarrier.set(vm)` → `pathStack.pushPathByName('GamePage', vm)`。`ArchiveService.restore()` 与 `GameSessionVM.loadFromRecord()` 已具备重放重建状态栈能力，无需新增序列化协议。

### 7.2 联机悔棋：主机保留状态栈以真正回滚

- `LanMatchHost` 新增 `private stateStack: BaseGameState[] = []`；在 `applyAndBroadcast()` 中 `this.state = next;` **之前** `this.stateStack.push(this.state)`（保留每步前局面）。
- `undoOneStep()`：若 `stateStack.length === 0` 返回 `false`；`const prev = this.stateStack.pop() as BaseGameState; this.state = prev; this.finished = false;`；调用 `this.events.onStateUpdated(this.state, -1)` 并广播携带权威状态的 `UNDO_ACK`（扩展 `LanProtocol.UndoPayload` 增加 `stateJson: string`，填充 `JSON.stringify(this.state)`）。
- `handleUndoRequest()` 仅在 `undoOneStep()` 成功时 `this.undoCount++` 并广播；失败则调用 `undoReject('没有可悔的棋')`，避免空扣次数。
- `LanMatchClient` 在 `UNDO_ACK` 分支解析 `stateJson` 并 `applyStateJson` → `events.onStateUpdated(this.state as BaseGameState, -1)`，双侧状态一致回退，轮次也随状态恢复，客机可重走。纯逻辑层改动，不触及 `@ohos.net.socket` API。

### 7.3 复盘播放间隔接入 `SettingsStore`

`GamePage.ets:115` 改为从已加载单例读取，并由 `SettingsStore.merge()` 保证 200~5000ms 边界：

```ts
private startAutoPlay(): void {
  this.stopAutoPlay();
  const interval: number = SettingsStore.getInstance().get().replaySpeedMs;
  this.vm.replayAutoPlay = true;
  this.autoPlayTimer = setInterval(() => {
    if (!this.vm.replayNext()) {
      this.stopAutoPlay();
    }
  }, interval);
}
```

在 `GameContent.aboutToAppear()` 或 `startAutoPlay()` 前确保 `SettingsStore.load(ctx)` 已完成（见 3.2）；如允许播放中改设置，可在 `SettingsPage.save()` 后通知当前 VM 重启定时器，最小实现只需启动瞬间读取一次。

---

## 8. 官方文档入口汇总

- 应用接续概述：https://developer.huawei.com/consumer/cn/doc/best-practices/bpta-continue-cast
- 应用接续数据迁移：https://developer.huawei.com/consumer/cn/doc/best-practices/bpta-continue-data
- `AbilityConstant`：https://developer.huawei.com/consumer/cn/doc/harmonyos-references/js-apis-app-ability-abilityconstant
- `module.json5` 配置：https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/module-configuration-file-V5
- 应用接入数据备份恢复：https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/app-file-backup-extension
- `BackupExtensionAbility` API：https://gitee.com/openharmony/docs/blob/master/zh-cn/application-dev/reference/apis-core-file-kit/js-apis-application-backupExtensionAbility.md
- `BackupExtensionContext` API：https://gitee.com/openharmony/docs/blob/master/zh-cn/application-dev/reference/apis-core-file-kit/js-apis-file-backupextensioncontext.md
- Preferences 持久化：https://gitee.com/openharmony/docs/blob/master/zh-cn/application-dev/reference/apis-arkdata/js-apis-data-preferences.md
- `@ohos.net.socket` API：https://gitee.com/openharmony/docs/blob/master/zh-cn/application-dev/reference/apis-network-kit/js-apis-socket.md
- 使用 Socket 访问网络：https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/socket-connection
- TS→ArkTS 适配规则：https://gitee.com/openharmony/docs/blob/master/zh-cn/application-dev/quick-start/typescript-to-arkts-migration-guide.md
- `@Observed`/`@ObjectLink`：https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/arkts-observed-and-objectlink
- `@Watch`：https://developer.huawei.com/consumer/cn/doc/HarmonyOS-Guides/arkts-watch
- `CanvasRenderingContext2D`：https://developer.huawei.com/consumer/cn/doc/harmonyos-references/ts-canvasrenderingcontext2d
