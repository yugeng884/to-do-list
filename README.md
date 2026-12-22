# 待办清单（TodoList）· HarmonyOS ArkTS

一个用 **HarmonyOS 7（API 26）+ ArkTS + ArkUI** 写的待办清单 App，Stage 模型，可直接在 DevEco Studio 26 打开运行。
配套一个**网页内测版**（`docs/prototype.html`），用来在没有模拟器/真机时验证交互。

当前构建：`entry-default-unsigned.hap` ≈ **463 KB**，零 ArkTS 警告。

---

## 一、功能

### 1. 三个页面（底部导航，可点可横滑）

| 页面 | 内容 |
| --- | --- |
| 待办 | 搜索、优先级筛选、任务列表、拖拽排序、右上角 ＋ 快捷菜单 |
| 已完成 | 完成数统计（按优先级 / 类型）、列表、清空全部（带确认） |
| 工作台 | 分区列表：分类 / 日历 / 背景 / 账号与数据 / 统计 / 关于，**点进分区才进入对应子页**（子页左上角 ‹ 返回） |

### 2. 任务能力

- ✅ 新建（＋ 菜单 → 添加任务，或空状态按钮，或任务选择面板）
- ✅ 编辑（**点卡片任意位置**进编辑面板；卡片上不再放编辑/删除按钮）
- ✅ 删除（编辑面板右上角「删除」；批量删除走任务选择面板）
- ✅ 完成 / 取消完成（点左侧圆圈）
- ✅ 优先级：无 / 低 / 中 / 高（手动设置）
- ✅ 任务类型：**11 种**——未分类 / 日常 / 学习 / 工作 / 其他 / 健康 / 财务 / 购物 / 家庭 / 娱乐 / 出行，每种一种颜色
- ✅ 截止时间：无 / 今天 / 明天 / 3 天 / 7 天 / **自定义日历**
- ✅ 照片背景：从相册选图，铺满整条卡片，文字自动转白
- ✅ 标题搜索（实时过滤 + **命中高亮** + 清空按钮）
- ✅ 多选：选择面板支持多选 → 批量删除 / **统一编辑**（批量改优先级、截止）
- ✅ 删除二次确认（批量删除、清空已完成）
- ✅ 背景主题：白色 / 黑色 / **自定义**（自定义里的「照片」「其他颜色」两张卡片叠放，点一下展开、再点收回；照片支持本地选图与现场拍照，颜色提供 12 种单色，深色自动切换深色文字）

### 3. 交互细节

- 水波纹点击反馈（优先级、按钮）+ 8ms 轻振动
- **工作台悬浮磁吸光晕**：鼠标悬停时卡片向指针轻微位移、浮起并带蓝色光晕（分区卡、返回键、导出按钮、主题卡、翻月键）
- **编辑/新建是整页**（从右侧滑入铺满，左上角 ‹ 返回，底部「取消 / 保存」），不再弹半屏浮层
- 列表项长按拖拽排序，顺序会持久化
- **底部页签点击时从点击点圆形扩散**铺满全屏完成切换；内容区仍可横滑（滑动切换）

---

## 二、排序与优先级规则（重点）

| 场景 | 规则 |
| --- | --- |
| 默认排序 | 按**创建时间正序**：早创建的在上 |
| 拖拽后 | 切到 **Manual** 模式，按拖拽序号排序 |
| 想恢复 | 顶部出现「按时间排序」，点一下回到时间正序 |
| 截止时间 | 未手动设优先级时按剩余天数升级：**>3 天=低，≤3 天=中，≤1 天=高**，逾期=高 |
| 手动优先级 | **手动设了就压住时间**，到期不会自动改（这是刻意的设计） |

---

## 三、工程结构

```
TodoList
├── AppScope/
│   ├── app.json5                        # 包名、版本、图标、名称
│   └── resources/base/{element,media}   # app_name、app_icon.png
├── build-profile.json5                  # compatibleSdkVersion 5.0.0(12) / targetSdkVersion 26.0.0
├── hvigorfile.ts / oh-package.json5
├── hvigor/hvigor-config.json5
├── docs/                                # 非工程代码：内测与文档
│   ├── prototype.html                   # 网页内测版（单文件，无依赖）
│   ├── dev-server.js                    # 本地服务 + 自动刷新（127.0.0.1:8765）
│   ├── 进度与建议.md                     # 自动巡检的上下文
│   └── *.png                            # 效果图 / 截图
├── 启动内测版.bat                        # 双击：起服务 + App 模式打开
└── entry/src/main/
    ├── module.json5                     # 入口 Ability、权限（VIBRATE）
    ├── ets/
    │   ├── entryability/EntryAbility.ets
    │   ├── pages/Index.ets              # 全部页面与交互（约 1500 行）
    │   ├── components/Ripple.ets        # RippleTag / RippleButton / RippleTab
    │   ├── model/Todo.ets               # 数据模型 + 截止/优先级推导
    │   └── service/
    │       ├── TodoRepository.ets       # Preferences 仓储（任务/排序/主题）
    │       └── PhotoService.ets         # 相册选图、复制到沙箱、删除清理
    └── resources/
        ├── base/element/{string,color}.json
        ├── dark/element/color.json      # 深色主题色板
        ├── base/{media,profile}/
        └── rawfile/
```

---

## 四、数据模型

```ts
interface Todo {
  id: string;
  title: string;
  note: string;
  done: boolean;
  priority: Priority;      // 0 无 1 低 2 中 3 高
  category: number;        // 0 未分类 1 日常 2 学习 3 工作 4 其他
  tagIds: string[];        // 预留
  orderIndex: number;      // 手动排序
  createdAt: number;
  updatedAt: number;
  completedAt: number;     // 0 = 未完成
  dueAt: number;           // 0 = 无截止
  bgImage: string;         // file:// 路径，空串表示无
}
```

存储：Preferences（`todo_list_store_v2`），键 `todos` / `sort_mode` / `theme_mode`。
页面不直接碰存储，统一走 `TodoRepository`；以后换关系型数据库只改这一个文件。

---

## 五、构建与运行

### 方式一：DevEco Studio
1. 打开 `D:\HarmonyProjects\TodoList`，等 Sync
2. Project Structure → Signing Configs 勾选自动签名
3. 选模拟器/真机 → Run

### 方式二：命令行（已实测可用）
```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File D:\HarmonyOS\build.ps1
```
产物：`entry\build\default\outputs\default\entry-default-unsigned.hap`

### 网页内测版（无设备时用）
```powershell
D:\HarmonyProjects\TodoList\启动内测版.bat
```
会启动本地服务并用 Edge App 模式打开独立窗口；**改代码后 1.5 秒内自动刷新**。

---

## 六、已知限制

- 未签名包装不到真机，需要登录华为账号自动签名
- 鸿蒙版拖拽排序使用 `List.onItemDrag*`，与 `LazyForEach` 有手势冲突，数据量大时需真机压测
- 网页内测版的数据在 localStorage（同一地址），鸿蒙版在应用沙箱，二者不互通
- 日历目前只做"点日期看当天任务"，没有月切换

## 七、下一步

见 [`docs/进度与建议.md`](docs/进度与建议.md)，自动巡检按该文件的清单推进。
