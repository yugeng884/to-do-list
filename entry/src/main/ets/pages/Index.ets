import { common, ConfigurationConstant } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import {
  Todo, Priority, SortMode,
  createTodo, makeTodo, withDone, withOrder, withEdited,
  dueText, daysLeft, effectivePriority, dueAtInDays
} from '../model/Todo';
import { Snapshot, TodoRepository } from '../service/TodoRepository';
import { RippleTag, RippleButton, RippleTab } from '../components/Ripple';
import { pickTaskBackground, removeBgImage, copyBgImage, takePhoto } from '../service/PhotoService';

const TAG: string = '[TodoList][Page]';

/** 待办列表的优先级筛选 */
enum PriorityFilter {
  All = 0,
  High = 1,
  Medium = 2,
  Low = 3
}

function pad2(n: number): string {
  return n < 10 ? `0${n}` : `${n}`;
}

function dayStart(ts: number): number {
  const d: Date = new Date(ts);
  d.setHours(0, 0, 0, 0);
  return d.getTime();
}

function formatTime(ts: number): string {
  if (ts <= 0) {
    return '';
  }
  const d: Date = new Date(ts);
  const diffDays: number = Math.round((dayStart(Date.now()) - dayStart(ts)) / 86400000);
  const hm: string = `${pad2(d.getHours())}:${pad2(d.getMinutes())}`;
  if (diffDays === 0) {
    return `今天 ${hm}`;
  }
  if (diffDays === 1) {
    return `昨天 ${hm}`;
  }
  const currentYear: number = new Date().getFullYear();
  if (d.getFullYear() === currentYear) {
    return `${pad2(d.getMonth() + 1)}-${pad2(d.getDate())} ${hm}`;
  }
  return `${d.getFullYear()}-${pad2(d.getMonth() + 1)}-${pad2(d.getDate())}`;
}

interface TitlePart {
  text: string;
  hit: boolean;
}

@Entry
@Component
struct Index {
  @State todos: Todo[] = [];
  @State sortMode: SortMode = SortMode.Auto;
  @State draft: string = '';
  @State doneExpanded: boolean = true;
  @State dragTitle: string = '';
  @State draggingId: string = '';
  @State lastDeleted: Todo[] = [];
  @State undoVisible: boolean = false;
  @State loaded: boolean = false;
  @State dueOnly: boolean = false;
  private undoTimer: number = -1;

  private dueCountNow(): number {
    return this.todos.filter((t: Todo) => !t.done && t.dueAt > 0 && dayStart(t.dueAt) <= dayStart(Date.now())).length;
  }

  // 底部 Tab：0=待办 1=已完成
  @State currentTab: number = 0;
  @State sliderPos: number = -1;
  private navWidth: number = 360;
  @State navGlowX: number = 0;
  @State navGlowY: number = 28;
  @State navLit: boolean = false;
  @State navOriginX: number = 0;
  @State navOriginY: number = 28;
  @State navWave: number = 1;
  private navTimer: number = -1;

  private touchNav(event: TouchEvent): void {
    if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
      this.navLit = false;
      return;
    }
    if (event.touches.length === 0) { return; }
    this.navGlowX = event.touches[0].x;
    this.navGlowY = event.touches[0].y;
    this.navLit = true;
    if (event.type !== TouchType.Down) { return; }
    this.navOriginX = this.navGlowX;
    this.navOriginY = this.navGlowY;
    clearTimeout(this.navTimer);
    this.navWave = 0;
    this.navTimer = setTimeout(() => {
      this.getUIContext().animateTo({ duration: 680, curve: Curve.EaseOut }, () => {
        this.navWave = 1;
      });
    }, 16);
  }

  @Builder
  navRing(radius: number) {
    Row().width(radius * 2).height(radius * 2).borderRadius(radius)
      .border({ width: 1.5, color: '#DBCDFFF2' })
      .shadow({ radius: 6, color: '#AA12C8A2' })
      .position({ x: this.navOriginX - radius, y: this.navOriginY - radius })
      .scale({ x: 0.06 + this.navWave, y: 0.06 + this.navWave })
      .opacity(1 - this.navWave).hitTestBehavior(HitTestMode.None)
  }

  private navPosition(): number {
    return this.sliderPos < 0 ? this.currentTab : this.sliderPos;
  }
  @State workTab: number = 0;
  @State workDetail: number = 0;
  @State magHot: number = -1;
  @State hoverKey: string = '';
  @State magTX: number = 0;
  @State magTY: number = 0;
  private magW: number = 320;
  @State themeMode: number = 0;
  @State themeBgKind: number = 0;
  @State themeBgValue: string = '';
  @State themeCustom: boolean = false;
  @State themeDeckOpen: number = -1;
  private themeColors: string[] = ['#F5F6F8', '#FFF4E5', '#E8F5E9', '#E3F2FD', '#F3E5F5', '#FCE4EC',
    '#FFFDE7', '#E0F7FA', '#ECEFF1', '#37474F', '#1B1B1F', '#263238'];
  @State exportHint: string = '';

  // 筛选
  @State filter: PriorityFilter = PriorityFilter.All;
  @State keyword: string = '';
  @State searchHistory: string[] = [];
  @State doneCatFilter: number = -1;
  @State donePrioFilter: number = -1;

  // 编辑弹层
  @State sheetVisible: boolean = false;
  @State editId: string = '';
  @State editTitle: string = '';
  @State editPriority: Priority = Priority.None;
  @State editBgImage: string = '';
  @State editDueAt: number = 0;
  @State editCategory: number = 0;
  @State calDay: number = 0;
  @State calMonthOffset: number = 0;

  // 多选模式：0=普通 1=多选编辑 2=多选删除
  @State selIntent: number = 0;
  @State selectedIds: string[] = [];

  // 弹层模式：0=编辑 1=新建
  @State sheetMode: number = 0;

  // 任务选择面板：1=编辑 2=删除 3=多选
  @State pickerMode: number = 0;
  @State pickerSel: string[] = [];
  @State pickerVisible: boolean = false;

  // 批量编辑面板
  @State batchVisible: boolean = false;
  @State batchPriority: number = -1;
  @State batchDue: number = -2;

  private repo: TodoRepository = new TodoRepository();
  private appContext: common.UIAbilityContext | null = null;
  private suppressRowClick: boolean = false;
  private swiperController: SwiperController = new SwiperController();

  aboutToAppear(): void {
    const context: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    if (context === undefined || context === null) {
      // Previewer 环境没有 Ability 上下文，直接以空数据运行，保证界面可看可点
      this.loaded = true;
      return;
    }
    this.appContext = context;
    this.repo.init(context)
      .then(() => this.repo.loadTheme())
      .then((mode: number) => {
        this.applyTheme(mode, false);
        return this.repo.loadSearchHistory();
      })
      .then((history: string[]) => {
        this.searchHistory = history;
        return this.repo.loadBgKind();
      })
      .then((kind: number) => {
        this.themeBgKind = kind;
        return this.repo.loadBgValue();
      })
      .then((value: string) => {
        this.themeBgValue = value;
        return this.repo.load();
      })
      .then((snapshot: Snapshot) => {
        this.todos = snapshot.todos;
        this.sortMode = snapshot.sortMode;
        this.loaded = true;
      })
      .catch((err: Error) => {
        console.error(`${TAG} 初始化失败: ${err.message}`);
        this.loaded = true;
      });
  }

  // ---------- 数据计算 ----------

  /** 待办列表：筛选 → 排序（Auto 按创建时间正序，Manual 按拖拽序号） */
  private pendingTodos(): Todo[] {
    let list: Todo[] = this.todos.filter((item: Todo) => !item.done);
    if (this.dueOnly) {
      list = list.filter((t: Todo) => t.dueAt > 0 && dayStart(t.dueAt) <= dayStart(Date.now()));
    }
    const kw: string = this.keyword.trim().toLowerCase();
    if (kw.length > 0) {
      list = list.filter((item: Todo) => item.title.toLowerCase().indexOf(kw) >= 0);
    }

    if (this.filter !== PriorityFilter.All) {
      let target: Priority = Priority.Low;
      if (this.filter === PriorityFilter.High) {
        target = Priority.High;
      } else if (this.filter === PriorityFilter.Medium) {
        target = Priority.Medium;
      }
      list = list.filter((item: Todo) => effectivePriority(item) === target);
    }

    if (this.sortMode === SortMode.Manual) {
      list.sort((a: Todo, b: Todo) => a.orderIndex - b.orderIndex);
    } else {
      list.sort((a: Todo, b: Todo) => a.createdAt - b.createdAt);
    }
    return list;
  }

  private doneTodos(): Todo[] {
    const list: Todo[] = this.todos.filter((item: Todo) => item.done);
    list.sort((a: Todo, b: Todo) => b.completedAt - a.completedAt);
    return list;
  }

  private dayDiffFromToday(ts: number): number {
    const a: Date = new Date();
    a.setHours(0, 0, 0, 0);
    const b: Date = new Date(ts);
    b.setHours(0, 0, 0, 0);
    return Math.round((a.getTime() - b.getTime()) / 86400000);
  }

  private doneGroupItems(which: number): Todo[] {
    return this.visibleDoneTodos().filter((item: Todo) => {
      const diff: number = this.dayDiffFromToday(item.completedAt);
      if (which === 0) {
        return diff === 0;
      }
      if (which === 1) {
        return diff === 1;
      }
      return diff >= 2;
    });
  }
  private visibleDoneTodos(): Todo[] {
    let list: Todo[] = this.doneTodos();
    const kw: string = this.keyword.trim().toLowerCase();
    if (kw.length > 0) {
      list = list.filter((item: Todo) => item.title.toLowerCase().indexOf(kw) >= 0);
    }
    if (this.doneCatFilter >= 0) {
      list = list.filter((item: Todo) => item.category === this.doneCatFilter);
    }
    if (this.donePrioFilter >= 0) {
      list = list.filter((item: Todo) => (effectivePriority(item) as number) === this.donePrioFilter);
    }
    return list;
  }
  private allPendingCount(): number {
    return this.todos.filter((item: Todo) => !item.done).length;
  }

  private priorityColor(p: Priority): ResourceColor {
    if (p === Priority.High) {
      return $r('app.color.color_priority_high');
    }
    if (p === Priority.Medium) {
      return $r('app.color.color_priority_medium');
    }
    if (p === Priority.Low) {
      return $r('app.color.color_priority_low');
    }
    return Color.Transparent;
  }

  private priorityLabel(p: Priority): string {
    if (p === Priority.High) {
      return '高';
    }
    if (p === Priority.Medium) {
      return '中';
    }
    if (p === Priority.Low) {
      return '低';
    }
    return '无';
  }

  // ---------- 数据操作 ----------

  private persist(): void {
    const snapshot: Snapshot = { todos: this.todos, sortMode: this.sortMode };
    this.repo.save(snapshot).catch((err: Error) => {
      console.error(`${TAG} 保存失败: ${err.message}`);
    });
  }

  private addTodo(): void {
    const title: string = this.draft.trim();
    if (title.length === 0) {
      return;
    }
    let maxOrder: number = -1;
    this.todos.forEach((item: Todo) => {
      if (item.orderIndex > maxOrder) {
        maxOrder = item.orderIndex;
      }
    });
    this.todos = this.todos.concat([createTodo(title, maxOrder + 1)]);
    this.draft = '';
    this.persist();
  }

  private toggleTodo(id: string): void {
    this.todos = this.todos.map((item: Todo) => item.id === id ? withDone(item, !item.done) : item);
    this.persist();
  }

  private removeTodo(id: string): void {
    const target: Todo[] = this.todos.filter((item: Todo) => item.id === id);
    this.rememberDeleted(target);

    this.todos = this.todos.filter((item: Todo) => item.id !== id);
    this.persist();
  }

  private clearDone(): void {
    const doneItems: Todo[] = this.todos.filter((item: Todo) => item.done);
    if (doneItems.length === 0) {
      return;
    }
    this.confirmDelete(doneItems.length, () => {
      this.rememberDeleted(doneItems);

      this.todos = this.todos.filter((item: Todo) => !item.done);
      this.persist();
    });
  }

  private categoryIds(): number[] {
    return [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10];
  }

  private catName(c: number): string {
    const names: string[] = ['未分类', '日常', '学习', '工作', '其他', '健康', '财务', '购物', '家庭', '娱乐', '出行'];
    if (c >= 0 && c < names.length) {
      return names[c];
    }
    return '未分类';
  }

  private catColor(c: number): ResourceColor {
    if (c === 1) {
      return $r('app.color.color_cat_daily');
    }
    if (c === 2) {
      return $r('app.color.color_cat_study');
    }
    if (c === 3) {
      return $r('app.color.color_cat_work');
    }
    if (c === 4) {
      return $r('app.color.color_cat_other');
    }
    if (c === 5) {
      return $r('app.color.color_cat_health');
    }
    if (c === 6) {
      return $r('app.color.color_cat_money');
    }
    if (c === 7) {
      return $r('app.color.color_cat_shopping');
    }
    if (c === 8) {
      return $r('app.color.color_cat_family');
    }
    if (c === 9) {
      return $r('app.color.color_cat_fun');
    }
    if (c === 10) {
      return $r('app.color.color_cat_travel');
    }
    return $r('app.color.color_text_tertiary');
  }

  private doneByPriority(p: Priority): number {
    return this.todos.filter((item: Todo) => item.done && effectivePriority(item) === p).length;
  }

  private doneByCategory(c: number): number {
    return this.todos.filter((item: Todo) => item.done && item.category === c).length;
  }
  private countByPriority(p: Priority): number {
    return this.todos.filter((item: Todo) => !item.done && effectivePriority(item) === p).length;
  }

  private countByCategory(c: number): number {
    return this.todos.filter((item: Todo) => !item.done && item.category === c).length;
  }

  private dayTasks(): Todo[] {
    if (this.calDay <= 0) {
      return [];
    }
    const base: Date = this.calBase();
    const target: number = new Date(base.getFullYear(), base.getMonth(), this.calDay).getTime();
    const list: Todo[] = this.todos.filter((item: Todo) => item.dueAt > 0 && this.dayStart(item.dueAt) === target);
    list.sort((a: Todo, b: Todo) => (a.done ? 1 : 0) - (b.done ? 1 : 0));
    return list;
  }
  // ---------- 背景主题 ----------

  private copyText(text: string, hint: string): void {
    try {
      const data: pasteboard.PasteData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
      pasteboard.getSystemPasteboard().setData(data)
        .then(() => {
          this.exportHint = hint;
          setTimeout(() => {
            this.exportHint = '';
          }, 3000);
        })
        .catch((err: Error) => {
          console.error(`[TodoList] 复制失败: ${err.message}`);
          this.exportHint = '复制失败';
        });
    } catch (e) {
      console.error(`[TodoList] 复制异常: ${JSON.stringify(e)}`);
      this.exportHint = '复制失败';
    }
  }

  private exportData(): void {
    this.copyText(JSON.stringify(this.todos), `已复制 ${this.todos.length} 条任务（JSON）`);
  }

  private buildTextExport(): string {
    const lines: string[] = [];
    lines.push(`待办清单（${this.todos.length} 条）`);
    lines.push('');
    this.pendingTodos().forEach((item: Todo) => {
      const due: string = item.dueAt > 0 ? dueText(item) : '无截止';
      const done: string = item.done ? '已完成' : '待办';
      lines.push(`[${done}] ${item.title}  |  ${this.catName(item.category)} · ${this.priorityLabel(effectivePriority(item))} · ${due}`);
    });
    this.doneTodos().forEach((item: Todo) => {
      lines.push(`[已完成] ${item.title}  |  ${this.catName(item.category)} · ${this.formatFull(item.completedAt)}`);
    });
    return lines.join('\n');
  }

  private exportText(): void {
    this.copyText(this.buildTextExport(), '已复制可读文本');
  }
  private handleKey(code: number, ctrl: boolean): void {
    if (ctrl && code === 2022) {
      this.currentTab = 0;
      this.swiperController.changeIndex(0, true);
      try {
        this.getUIContext().getFocusController().requestFocus('todoSearch');
      } catch (e) {
        console.error(`[TodoList] 聚焦搜索框失败: ${JSON.stringify(e)}`);
      }
      return;
    }
    if (code === 2070) {
      if (this.sheetVisible || this.pickerVisible || this.batchVisible) {
        this.sheetVisible = false;
        this.pickerVisible = false;
        this.batchVisible = false;
      }
      return;
    }
    if (code === 2054) {
      if (!this.sheetVisible && !this.pickerVisible && !this.batchVisible) {
        this.startCreate();
      }
    }
  }
  private pageBg(): ResourceColor {
    return this.themeBgKind === 0 ? $r('app.color.color_page_bg') : Color.Transparent;
  }

  private rootBg(): ResourceColor {
    return this.themeBgKind === 1 ? this.themeBgValue : $r('app.color.color_page_bg');
  }

  private applyThemeColor(color: string): void {
    this.themeBgKind = 1;
    this.themeBgValue = color;
    this.repo.saveBg(1, color).catch((err: Error) => {
      console.error(`[TodoList] 保存背景失败: ${err.message}`);
    });
  }

  private async pickThemePhoto(): Promise<void> {
    const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const uri: string = await pickTaskBackground(ctx);
    if (uri.length > 0) {
      this.themeBgKind = 2;
      this.themeBgValue = uri;
      this.repo.saveBg(2, uri).catch((err: Error) => {
        console.error(`[TodoList] 保存背景失败: ${err.message}`);
      });
    }
  }

  private async shootThemePhoto(): Promise<void> {
    const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const uri: string = await takePhoto(ctx);
    if (uri.length > 0) {
      this.themeBgKind = 2;
      this.themeBgValue = uri;
      this.repo.saveBg(2, uri).catch((err: Error) => {
        console.error(`[TodoList] 保存背景失败: ${err.message}`);
      });
    }
  }

  private clearThemeBg(): void {
    this.themeBgKind = 0;
    this.themeBgValue = '';
    this.repo.saveBg(0, '').catch((err: Error) => {
      console.error(`[TodoList] 保存背景失败: ${err.message}`);
    });
  }
  private applyTheme(mode: number, persist: boolean): void {
    this.themeMode = mode;
    try {
      const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
      if (ctx) {
        ctx.getApplicationContext().setColorMode(
          mode === 1 ? ConfigurationConstant.ColorMode.COLOR_MODE_DARK : ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT
        );
      }
    } catch (e) {
      console.error(`[TodoList] 设置背景模式失败: ${JSON.stringify(e)}`);
    }
    if (persist) {
      this.repo.saveTheme(mode).catch((err: Error) => {
        console.error(`[TodoList] 保存主题失败: ${err.message}`);
      });
    }
  }
  // ---------- 工作台 · 日历 ----------

  private dayStart(ts: number): number {
    const d: Date = new Date(ts);
    d.setHours(0, 0, 0, 0);
    return d.getTime();
  }

  private calBase(): Date {
    const now: Date = new Date();
    return new Date(now.getFullYear(), now.getMonth() + this.calMonthOffset, 1);
  }

  private dueCount(day: number): number {
    const base: Date = this.calBase();
    const target: number = new Date(base.getFullYear(), base.getMonth(), day).getTime();
    return this.todos.filter((item: Todo) => !item.done && item.dueAt > 0 && this.dayStart(item.dueAt) === target).length;
  }

  private calWeeks(): number[][] {
    const base: Date = this.calBase();
    const first: number = new Date(base.getFullYear(), base.getMonth(), 1).getDay();
    const total: number = new Date(base.getFullYear(), base.getMonth() + 1, 0).getDate();
    const cells: number[] = [];
    for (let i = 0; i < first; i++) {
      cells.push(0);
    }
    for (let d = 1; d <= total; d++) {
      cells.push(d);
    }
    while (cells.length % 7 !== 0) {
      cells.push(0);
    }
    const weeks: number[][] = [];
    for (let i = 0; i < cells.length; i += 7) {
      weeks.push(cells.slice(i, i + 7));
    }
    return weeks;
  }

  private todayDay(): number {
    return new Date().getDate();
  }
  // ---------- 任务选择面板 ----------

  private pickerTitle(): string {
    if (this.pickerMode === 1) {
      return '选择要编辑的任务';
    }
    if (this.pickerMode === 2) {
      return '选择要删除的任务';
    }
    return '多选任务';
  }

  private openPicker(mode: number): void {
    this.pickerMode = mode;
    this.pickerSel = [];
    this.pickerVisible = true;
  }

  private togglePicker(id: string): void {
    if (this.pickerSel.indexOf(id) >= 0) {
      this.pickerSel = this.pickerSel.filter((x: string) => x !== id);
    } else {
      this.pickerSel = this.pickerSel.concat([id]);
    }
  }

  private deletePicked(): void {
    const ids: string[] = this.pickerSel;
    if (ids.length === 0) {
      return;
    }
    this.confirmDelete(ids.length, () => {
      this.rememberDeleted(this.todos.filter((item: Todo) => ids.indexOf(item.id) >= 0));

      this.todos = this.todos.filter((item: Todo) => ids.indexOf(item.id) < 0);
      this.pickerVisible = false;
      this.pickerSel = [];
      this.persist();
    });
  }

  private openBatch(): void {
    this.batchPriority = -1;
    this.batchDue = -2;
    this.batchVisible = true;
  }

  private applyBatch(): void {
    const ids: string[] = this.pickerSel;
    this.todos = this.todos.map((item: Todo) => {
      if (ids.indexOf(item.id) < 0) {
        return item;
      }
      let p: Priority = item.priority;
      if (this.batchPriority >= 0) {
        p = this.batchPriority as Priority;
      }
      let d: number = item.dueAt;
      if (this.batchDue === -1) {
        d = 0;
      } else if (this.batchDue >= 0) {
        d = dueAtInDays(this.batchDue);
      }
      return withEdited(item, item.title, p, item.bgImage, d, item.category);
    });
    this.batchVisible = false;
    this.pickerVisible = false;
    this.pickerSel = [];
    this.persist();
  }
  // ---------- 右上角快捷菜单 ----------

  private startCreate(): void {
    this.sheetMode = 1;
    this.editId = '';
    this.editTitle = '';
    this.editPriority = Priority.None;
    this.editBgImage = '';
    this.editDueAt = 0;
    this.editCategory = 0;
    this.sheetVisible = true;
  }

  private startCreateOn(day: number): void {
    const base: Date = this.calBase();
    this.sheetMode = 1;
    this.editId = '';
    this.editTitle = '';
    this.editPriority = Priority.None;
    this.editBgImage = '';
    this.editCategory = 0;
    this.editDueAt = new Date(base.getFullYear(), base.getMonth(), day, 23, 59, 59, 0).getTime();
    this.sheetVisible = true;
  }
  private startSelect(intent: number): void {
    this.selIntent = intent;
    this.selectedIds = [];
  }

  private exitSelect(): void {
    this.selIntent = 0;
    this.selectedIds = [];
  }

  private isSelected(id: string): boolean {
    return this.selectedIds.indexOf(id) >= 0;
  }

  private toggleSelect(id: string): void {
    if (this.isSelected(id)) {
      this.selectedIds = this.selectedIds.filter((x: string) => x !== id);
    } else {
      this.selectedIds = this.selectedIds.concat([id]);
    }
  }

  private deleteSelected(): void {
    const ids: string[] = this.selectedIds;
    this.rememberDeleted(this.todos.filter((item: Todo) => ids.indexOf(item.id) >= 0));
    this.todos = this.todos.filter((item: Todo) => ids.indexOf(item.id) < 0);
    this.exitSelect();
    this.persist();
  }
  private rememberDeleted(items: Todo[]): void {
    if (items.length === 0) {
      return;
    }
    clearTimeout(this.undoTimer);
    this.lastDeleted = this.lastDeleted.concat(items);
    this.undoVisible = true;
    this.undoTimer = setTimeout(() => {
      this.undoVisible = false;
      this.lastDeleted.forEach((deleted: Todo) => {
        if (deleted.bgImage.length > 0 && deleted.bgImage !== this.themeBgValue &&
          !this.todos.some((live: Todo) => live.bgImage === deleted.bgImage)) {
          removeBgImage(deleted.bgImage);
        }
      });
      this.lastDeleted = [];
    }, 5000);
  }

  private undoDelete(): void {
    if (this.lastDeleted.length === 0) {
      return;
    }
    clearTimeout(this.undoTimer);
    this.todos = this.todos.concat(this.lastDeleted);
    this.lastDeleted = [];
    this.undoVisible = false;
    this.persist();
  }
  private rememberSearch(): void {
    const word: string = this.keyword.trim();
    if (word.length === 0) {
      return;
    }
    const rest: string[] = this.searchHistory.filter((w: string) => w !== word);
    const next: string[] = [word].concat(rest).slice(0, 5);
    this.searchHistory = next;
    this.repo.saveSearchHistory(next).catch((err: Error) => {
      console.error(`[TodoList] 保存搜索历史失败: ${err.message}`);
    });
  }

  private clearSearchHistory(): void {
    this.searchHistory = [];
    this.repo.saveSearchHistory([]).catch((err: Error) => {
      console.error(`[TodoList] 清空搜索历史失败: ${err.message}`);
    });
  }
  private dragScale(item: Todo): ScaleOptions {
    return this.draggingId === item.id ? { x: 0.97, y: 0.97 } : { x: 1, y: 1 };
  }
  private skeletonIdx(count: number): number[] {
    const arr: number[] = [];
    for (let i = 0; i < count; i++) {
      arr.push(i);
    }
    return arr;
  }
  private titleParts(title: string): TitlePart[] {
    const parts: TitlePart[] = [];
    const kw: string = this.keyword.trim();
    if (kw.length === 0) {
      parts.push({ text: title, hit: false });
      return parts;
    }
    const lower: string = title.toLowerCase();
    const k: string = kw.toLowerCase();
    let start: number = 0;
    let idx: number = lower.indexOf(k);
    while (idx >= 0) {
      if (idx > start) {
        parts.push({ text: title.substring(start, idx), hit: false });
      }
      parts.push({ text: title.substring(idx, idx + k.length), hit: true });
      start = idx + k.length;
      idx = lower.indexOf(k, start);
    }
    if (start < title.length) {
      parts.push({ text: title.substring(start), hit: false });
    }
    return parts;
  }
  private dueColor(item: Todo): ResourceColor {
    if (item.dueAt <= 0) {
      return $r('app.color.color_text_tertiary');
    }
    const n: number = daysLeft(item.dueAt);
    if (n <= 1) {
      return $r('app.color.color_priority_high');
    }
    if (n <= 3) {
      return $r('app.color.color_priority_medium');
    }
    return $r('app.color.color_text_secondary');
  }

  private isDueSelected(days: number): boolean {
    if (days < 0) {
      return this.editDueAt <= 0;
    }
    return this.editDueAt > 0 && daysLeft(this.editDueAt) === days;
  }
  private formatFull(ts: number): string {
    if (ts <= 0) {
      return '—';
    }
    const d: Date = new Date(ts);
    return `${d.getFullYear()}-${pad2(d.getMonth() + 1)}-${pad2(d.getDate())} ${pad2(d.getHours())}:${pad2(d.getMinutes())}`;
  }

  private editingTodo(): Todo | null {
    const arr: Todo[] = this.todos.filter((t: Todo) => t.id === this.editId);
    return arr.length > 0 ? arr[0] : null;
  }

  private timelineText(): string {
    const item: Todo | null = this.editingTodo();
    if (item === null) {
      return '';
    }
    const created: string = this.formatFull(item.createdAt);
    const due: string = item.dueAt > 0 ? dueText(item) : '未设置';
    const done: string = item.done ? this.formatFull(item.completedAt) : '未完成';
    return `创建 ${created}   截止 ${due}   完成 ${done}`;
  }
  private isCustomDue(): boolean {
    if (this.editDueAt <= 0) {
      return false;
    }
    const n: number = daysLeft(this.editDueAt);
    return !(n === 0 || n === 1 || n === 3 || n === 7);
  }

  private customDueLabel(): string {
    if (!this.isCustomDue()) {
      return '自定义';
    }
    const d: Date = new Date(this.editDueAt);
    return `${d.getMonth() + 1}-${d.getDate()}`;
  }

  private openDatePicker(): void {
    const base: Date = this.editDueAt > 0 ? new Date(this.editDueAt) : new Date();
    this.getUIContext().showDatePickerDialog({
      start: new Date(2020, 0, 1),
      end: new Date(2040, 11, 31),
      selected: base,
      onDateAccept: (value: Date) => {
        const d: Date = new Date(value.getTime());
        d.setHours(23, 59, 59, 0);
        this.editDueAt = d.getTime();
      }
    });
  }
  private openEdit(item: Todo): void {
    this.sheetMode = 0;
    this.editId = item.id;
    this.editTitle = item.title;
    this.editPriority = item.priority;
    this.editBgImage = item.bgImage;
    this.editDueAt = item.dueAt;
    this.editCategory = item.category;
    this.sheetVisible = true;
  }

  private saveEdit(): void {
    const title: string = this.editTitle.trim();
    if (title.length === 0) {
      return;
    }
    if (this.sheetMode === 1) {
      let maxOrder: number = -1;
      this.todos.forEach((item: Todo) => {
        if (item.orderIndex > maxOrder) {
          maxOrder = item.orderIndex;
        }
      });
      const base: Todo = createTodo(title, maxOrder + 1);
      this.todos = this.todos.concat([withEdited(base, title, this.editPriority, this.editBgImage, this.editDueAt, this.editCategory)]);
    } else {
      this.todos = this.todos.map((item: Todo) => item.id === this.editId ? withEdited(item, title, this.editPriority, this.editBgImage, this.editDueAt, this.editCategory) : item);
    }
    this.sheetVisible = false;
    this.persist();
  }

  /** 在编辑弹层里删除当前任务 */
  private duplicateTodo(item: Todo): void {
    let maxOrder: number = -1;
    this.todos.forEach((t: Todo) => {
      if (t.orderIndex > maxOrder) {
        maxOrder = t.orderIndex;
      }
    });
    const copy: Todo = {
      id: `${Date.now()}-${Math.floor(Math.random() * 100000)}`,
      title: `${item.title}（副本）`,
      note: item.note,
      done: false,
      priority: item.priority,
      tagIds: item.tagIds,
      orderIndex: maxOrder + 1,
      createdAt: Date.now(),
      updatedAt: Date.now(),
      completedAt: 0,
      bgImage: copyBgImage(item.bgImage),
      dueAt: item.dueAt,
      category: item.category
    };
    this.todos = this.todos.concat([copy]);
    this.sheetVisible = false;
    this.persist();
  }
  private confirmDelete(count: number, action: () => void): void {
    if (count <= 0) {
      return;
    }
    this.getUIContext().showAlertDialog({
      title: `删除 ${count} 项任务`,
      message: '删除后无法恢复，确定继续吗？',
      autoCancel: true,
      primaryButton: {
        value: '取消',
        action: () => {}
      },
      secondaryButton: {
        value: '删除',
        fontColor: $r('app.color.color_danger'),
        action: () => {
          action();
        }
      }
    });
  }
  private deleteEditing(): void {
    const editing: Todo[] = this.todos.filter((item: Todo) => item.id === this.editId);
    this.rememberDeleted(editing);

    this.todos = this.todos.filter((item: Todo) => item.id !== this.editId);
    this.sheetVisible = false;
    this.persist();
  }

  /** 从系统相册挑一张照片作为任务卡片背景 */
  private async pickBackground(): Promise<void> {
    if (this.appContext === null) {
      console.error(`${TAG} 当前环境无法打开相册`);
      return;
    }
    const uri: string = await pickTaskBackground(this.appContext);
    if (uri.length > 0) {
      this.editBgImage = uri;
    }
  }

  /** 空列表时的一键示例数据，方便快速体验 */
  private addSamples(): void {
    const now: number = Date.now();
    const samples: Todo[] = [
      makeTodo('买猫粮', 0, Priority.High, now - 2 * 86400000),
      makeTodo('写周报', 1, Priority.Medium, now - 86400000),
      makeTodo('预约体检', 2, Priority.Low, now - 3600000)
    ];
    this.todos = this.todos.concat(samples);
    this.persist();
  }

  /** 拖拽落位：重排待办顺序，并把排序模式切到 Manual */
  private moveItem(from: number, to: number): void {
    const list: Todo[] = this.pendingTodos();
    if (from < 0 || from >= list.length) {
      return;
    }
    const moved: Todo = list[from];
    list.splice(from, 1);
    let target: number = to;
    if (target < 0) {
      target = 0;
    }
    if (target > list.length) {
      target = list.length;
    }
    list.splice(target, 0, moved);

    const reordered: Todo[] = [];
    for (let i = 0; i < list.length; i++) {
      reordered.push(withOrder(list[i], i));
    }
    const doneList: Todo[] = this.todos.filter((item: Todo) => item.done);
    this.todos = reordered.concat(doneList);
    this.sortMode = SortMode.Manual;
    this.persist();
  }

  private resetToTimeOrder(): void {
    this.sortMode = SortMode.Auto;
    this.persist();
  }

  // ---------- UI ----------

  @Builder
  headerBar() {
    Column({ space: 6 }) {
      Row() {
        Text('我的待办').fontSize(26).fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.color_text_primary')).layoutWeight(1)
          .layoutWeight(1)

        if (this.sortMode === SortMode.Manual) {
          Text('按时间排序')
            .fontSize(12)
            .fontColor($r('app.color.color_primary'))
            .padding({ left: 12, right: 12, top: 7, bottom: 7 })
            .borderRadius(14)
            .backgroundColor($r('app.color.color_chip_bg'))
            .onClick(() => {
              this.resetToTimeOrder();
            })
            .margin({ right: 8 })
        }

        if (this.selIntent > 0) {
          Text('取消')
            .fontSize(12)
            .fontColor($r('app.color.color_text_secondary'))
            .padding({ left: 12, right: 12, top: 7, bottom: 7 })
            .borderRadius(14)
            .backgroundColor($r('app.color.color_chip_bg'))
            .onClick(() => {
              this.exitSelect();
            })
        } else {
          Button('＋ 新建').height(40).fontSize(14).fontColor(Color.White)
            .backgroundColor('#096B59').enabled(this.loaded).onClick(() => { this.startCreate(); })
          Text('•••').width(42).height(42).textAlign(TextAlign.Center)
            .fontColor($r('app.color.color_text_primary')).accessibilityText('更多任务操作')

          .bindMenu([
            { value: '添加任务', action: () => { this.startCreate(); } },
            { value: '编辑任务', action: () => { this.openPicker(1); } },
            { value: '删除任务', action: () => { this.openPicker(2); } },
            { value: '多选', action: () => { this.openPicker(3); } }
          ])
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Row({ space: 12 }) {
        Column({ space: 5 }) {
          Text(`剩余 ${this.allPendingCount()} 项`).fontSize(21).fontWeight(FontWeight.Bold).fontColor(Color.White)
          Text(`已完成 ${this.todos.length - this.allPendingCount()} / ${this.todos.length} 项`).fontSize(12).fontColor('#D4F1E8')
          Progress({ value: this.completionRate(), total: 100, type: ProgressType.Linear })
            .width('96%').height(6).color('#B2F4CB').backgroundColor('#487E76')
            .animation({ duration: 280, curve: Curve.EaseOut })
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        Button(this.dueOnly ? '取消到期筛选' : `今日及逾期 · ${this.dueCountNow()}`)
          .fontSize(13).height(40).backgroundColor(this.dueOnly ? '#FFE2A1' : '#DAF6EA').fontColor('#10473F')
          .onClick(() => { this.dueOnly = !this.dueOnly; })
      }.width('100%').padding(16).borderRadius(22)
        .linearGradient({ angle: 112, colors: [['#103D3B', 0], ['#127564', 1]] })
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
    .padding({ top: 18, bottom: 10 })
  }

  @Builder
  filterChip(label: string, value: PriorityFilter) {
    Text(label)
      .fontSize(12)
      .fontColor(this.filter === value ? Color.White : $r('app.color.color_text_secondary'))
      .height(36).layoutWeight(1).textAlign(TextAlign.Center).borderRadius(18)
      .backgroundColor(this.filter === value ? $r('app.color.color_chip_active_bg') : $r('app.color.color_chip_bg'))
      .onClick(() => {
        this.filter = value;
        if (value === PriorityFilter.All) { this.dueOnly = false; }
      })
  }

  @Builder
  searchBar() {
    Row({ space: 8 }) {
      Text('🔍')
        .fontSize(13)
      TextInput({ placeholder: '搜索任务标题', text: this.keyword })
        .id('todoSearch')
        .placeholderColor($r('app.color.color_text_tertiary'))
        .fontSize(14)
        .fontColor($r('app.color.color_text_primary'))
        .height(40)
        .layoutWeight(1)
        .padding({ left: 0, right: 8 })
        .backgroundColor(Color.Transparent)
        .onChange((value: string) => {
          this.keyword = value;
        })
      if (this.keyword.length > 0) {
        Text('✕')
          .fontSize(13)
          .fontColor($r('app.color.color_text_tertiary'))
          .padding(6)
          .onClick(() => {
            this.rememberSearch();
            this.keyword = '';
          })
      }
    }
    .width('100%')
    .height(40)
    .padding({ left: 12, right: 8 })
    .borderRadius(20)
    .backgroundColor($r('app.color.color_chip_bg'))

    if (this.keyword.length === 0 && this.searchHistory.length > 0) {
      Row({ space: 6 }) {
        ForEach(this.searchHistory, (word: string) => {
          Text(word)
            .fontSize(11)
            .fontColor($r('app.color.color_text_secondary'))
            .padding({ left: 10, right: 10, top: 4, bottom: 4 })
            .borderRadius(11)
            .backgroundColor($r('app.color.color_chip_bg'))
            .onClick(() => {
              this.keyword = word;
            })
        }, (word: string) => word)

        Blank()

        Text('清除')
          .fontSize(11)
          .fontColor($r('app.color.color_text_tertiary'))
          .padding({ left: 6, right: 2, top: 4, bottom: 4 })
          .onClick(() => {
            this.clearSearchHistory();
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      .padding({ top: 6 })
    }
  }
  @Builder
  filterBar() {
    Row({ space: 8 }) {
      this.filterChip('全部', PriorityFilter.All)
      this.filterChip('高', PriorityFilter.High)
      this.filterChip('中', PriorityFilter.Medium)
      this.filterChip('低', PriorityFilter.Low)
      Blank()
      Text(`${this.pendingTodos().length}/${this.allPendingCount()}`)
        .fontSize(11)
        .fontColor($r('app.color.color_text_tertiary'))
    }
    .width('100%')
    .padding({ top: 10, bottom: 12 })
  }

  @Builder
  dragItemPreview() {
    Row() {
      Text(this.dragTitle)
        .fontSize(15)
        .fontColor($r('app.color.color_text_primary'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('90%')
    .padding({ left: 18, right: 18, top: 16, bottom: 16 })
    .backgroundColor($r('app.color.color_card_bg'))
    .borderRadius(16)
    .shadow({ radius: 16, color: $r('app.color.color_shadow'), offsetX: 0, offsetY: 8 })
  }

  @Builder
  highlightedTitle(title: string, hasBg: boolean, done: boolean) {
    Text() {
      ForEach(this.titleParts(title), (part: TitlePart, index: number) => {
        Span(part.text)
          .fontColor(part.hit ? (hasBg ? '#FFE08A' : $r('app.color.color_primary'))
            : (hasBg ? Color.White : (done ? $r('app.color.color_text_done') : $r('app.color.color_text_primary'))))
          .fontWeight(part.hit ? FontWeight.Bold : FontWeight.Normal)
      }, (part: TitlePart, index: number) => `${index}-${part.hit}`)
    }
    .fontSize(done ? 15 : 16)
    .decoration({
      type: done ? TextDecorationType.LineThrough : TextDecorationType.None,
      color: done ? (hasBg ? '#DDDDDD' : $r('app.color.color_text_done')) : Color.Transparent
    })
    .maxLines(done ? 1 : (hasBg ? 1 : 2))
    .textOverflow({ overflow: TextOverflow.Ellipsis })
    .textShadow({ radius: hasBg ? 6 : 0, color: '#66000000', offsetX: 0, offsetY: 1 })
  }
  @Builder
  todoRow(item: Todo) {
    Stack({ alignContent: Alignment.Center }) {
      if (item.bgImage.length > 0) {
        Image(item.bgImage)
          .width('100%')
          .height(96)
          .objectFit(ImageFit.Cover)
          .draggable(false)
        Column()
          .width('100%')
          .height(96)
          .backgroundColor('#59000000')
      }

      Row({ space: 12 }) {
        // 优先级色条
        Row()
          .width(4)
          .height(30)
          .borderRadius(2)
          .backgroundColor(this.priorityColor(effectivePriority(item)))

        if (this.selIntent > 0) {
          Row() {
            if (this.isSelected(item.id)) {
              Text('✓')
                .fontSize(12)
                .fontColor(Color.White)
            }
          }
          .width(22)
          .height(22)
          .borderRadius(11)
          .borderWidth(1.5)
          .borderColor(this.isSelected(item.id) ? $r('app.color.color_primary') : $r('app.color.color_text_tertiary'))
          .backgroundColor(this.isSelected(item.id) ? $r('app.color.color_primary') : Color.Transparent)
          .justifyContent(FlexAlign.Center)
        } else {
          Checkbox({ name: item.id, group: 'pending' })
            .select(item.done)
            .selectedColor($r('app.color.color_primary'))
            .width(22)
            .height(22)
            .onClick(() => {
              this.suppressRowClick = true;
              setTimeout(() => {
                this.suppressRowClick = false;
              }, 260);
              this.toggleTodo(item.id);
            })
        }

        Column({ space: 4 }) {
          this.highlightedTitle(item.title, item.bgImage.length > 0, false)
          Row({ space: 6 }) {
            Text(item.category > 0 ? this.catName(item.category) : formatTime(item.createdAt))
              .fontSize(11)
              .fontColor(item.bgImage.length > 0 ? '#EDEDED' : $r('app.color.color_text_tertiary'))
            if (effectivePriority(item) !== Priority.None) {
              Text(this.priorityLabel(effectivePriority(item)))
                .fontSize(10)
                .fontColor(item.bgImage.length > 0 ? Color.White : this.priorityColor(effectivePriority(item)))
                .padding({ left: 5, right: 5, top: 1, bottom: 1 })
                .borderRadius(6)
                .backgroundColor(item.bgImage.length > 0 ? '#4DFFFFFF' : $r('app.color.color_chip_bg'))
            }
            if (item.dueAt > 0) {
              Text(dueText(item))
                .fontSize(10)
                .fontColor(item.bgImage.length > 0 ? Color.White : this.dueColor(item))
                .padding({ left: 5, right: 5, top: 1, bottom: 1 })
                .borderRadius(6)
                .backgroundColor(item.bgImage.length > 0 ? '#66FFFFFF' : $r('app.color.color_chip_bg'))
            }
          }
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Text('›')
          .fontSize(18)
          .fontColor(item.bgImage.length > 0 ? '#B0FFFFFF' : $r('app.color.color_text_tertiary'))
          .padding({ left: 6 })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      .padding({ left: 10, right: 10, top: 14, bottom: 14 })
    }
    .width('100%')
    .borderRadius(19).border({ width: 1, color: $r('app.color.color_divider') })
    .backgroundColor(item.bgImage.length > 0 ? Color.Transparent : $r('app.color.color_card_bg'))
    .clip(true)
    .onClick(() => {
      if (this.selIntent === 1) {
        this.openEdit(item);
        return;
      }
      if (this.selIntent === 2) {
        this.toggleSelect(item.id);
        return;
      }
      if (this.suppressRowClick) {
        return;
      }
      this.openEdit(item);
    })
  }

  @Builder
  skeletonList(count: number) {
    Column({ space: 10 }) {
      ForEach(this.skeletonIdx(count), (i: number) => {
        Row({ space: 12 }) {
          Row()
            .width(4)
            .height(30)
            .borderRadius(2)
            .backgroundColor($r('app.color.color_chip_bg'))
          Row()
            .width(22)
            .height(22)
            .borderRadius(11)
            .backgroundColor($r('app.color.color_chip_bg'))
          Column({ space: 6 }) {
            Row()
              .width('60%')
              .height(10)
              .borderRadius(5)
              .backgroundColor($r('app.color.color_chip_bg'))
            Row()
              .width('40%')
              .height(8)
              .borderRadius(4)
              .backgroundColor($r('app.color.color_chip_bg'))
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
        }
        .width('100%')
        .padding(14)
        .borderRadius(16)
        .backgroundColor($r('app.color.color_card_bg'))
      }, (i: number) => `${i}`)
    }
    .width('100%')
  }
  @Builder
  emptyArt() {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        Row()
          .width(10)
          .height(10)
          .borderRadius(5)
          .backgroundColor($r('app.color.color_primary'))
        Row()
          .width(46)
          .height(7)
          .borderRadius(3.5)
          .backgroundColor($r('app.color.color_chip_bg'))
      }

      Row({ space: 8 }) {
        Row()
          .width(10)
          .height(10)
          .borderRadius(5)
          .borderWidth(1.5)
          .borderColor($r('app.color.color_text_tertiary'))
        Row()
          .width(40)
          .height(7)
          .borderRadius(3.5)
          .backgroundColor($r('app.color.color_chip_bg'))
      }

      Row({ space: 8 }) {
        Row()
          .width(10)
          .height(10)
          .borderRadius(5)
          .borderWidth(1.5)
          .borderColor($r('app.color.color_text_tertiary'))
        Row()
          .width(34)
          .height(7)
          .borderRadius(3.5)
          .backgroundColor($r('app.color.color_chip_bg'))
      }
    }
    .padding(16)
    .borderRadius(16)
    .backgroundColor($r('app.color.color_card_bg'))
    .border({ width: 1, color: $r('app.color.color_divider') })
  }
  @Builder
  pendingSection() {
    if (!this.loaded) {
      this.skeletonList(3)
    } else if (this.pendingTodos().length === 0) {
      Column({ space: 10 }) {
        this.emptyArt()

        Text(this.allPendingCount() === 0 ? '暂无待办' : (this.keyword.trim().length > 0 ? '没有匹配的任务' : '当前筛选下没有任务'))
          .fontSize(16)
          .fontColor($r('app.color.color_text_secondary'))
        Text(this.allPendingCount() === 0 ? '点右上角 ＋ 添加第一个任务' : '试试切换筛选或清空搜索')
          .fontSize(12)
          .fontColor($r('app.color.color_text_tertiary'))
        if (this.allPendingCount() === 0) {
          Text('＋ 新建任务')
            .fontSize(14)
            .fontColor(Color.White)
            .padding({ left: 26, right: 26, top: 11, bottom: 11 })
            .borderRadius(22)
            .backgroundColor($r('app.color.color_primary'))
            .onClick(() => {
              this.startCreate();
            })

          Text('填充示例数据')
            .fontSize(12)
            .fontColor($r('app.color.color_primary'))
            .padding({ top: 6, bottom: 6 })
            .onClick(() => {
              this.addSamples();
            })
        } else {
          Text('重置筛选和搜索')
            .fontSize(13)
            .fontColor($r('app.color.color_primary'))
            .padding({ left: 16, right: 16, top: 9, bottom: 9 })
            .borderRadius(18)
            .backgroundColor($r('app.color.color_chip_bg'))
            .onClick(() => {
              this.keyword = '';
              this.filter = PriorityFilter.All;
              this.dueOnly = false;
            })
        }
      }
      .width('100%')
      .layoutWeight(1)
      .justifyContent(FlexAlign.Center)
    } else {
      List({ space: 10 }) {
        ForEach(this.pendingTodos(), (item: Todo) => {
          ListItem() {
            this.todoRow(item)
          }
          .scale(this.dragScale(item))
          .opacity(this.draggingId === item.id ? 0.55 : 1)
          .animation({ duration: 160, curve: Curve.EaseOut })
        }, (item: Todo) => `${item.id}-${item.updatedAt}-${this.keyword}`)
      }
      .width('100%')
      .layoutWeight(1)
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
      .padding({ bottom: 8 })
      .onItemDragStart((event: ItemDragInfo, itemIndex: number) => {
        const list: Todo[] = this.pendingTodos();
        this.dragTitle = (itemIndex >= 0 && itemIndex < list.length) ? list[itemIndex].title : '';
        this.draggingId = (itemIndex >= 0 && itemIndex < list.length) ? list[itemIndex].id : '';
        return (): void => {
          this.dragItemPreview();
        };
      })
      .onItemDrop((event: ItemDragInfo, itemIndex: number, insertIndex: number, isSuccess: boolean) => {
        this.draggingId = '';
        if (isSuccess) {
          this.moveItem(itemIndex, insertIndex);
        }
      })
    }
  }

  @Builder
  doneStatPill(label: string, count: number, color: ResourceColor) {
    Text(`${label} ${count}`)
      .fontSize(11)
      .fontColor(count > 0 ? color : $r('app.color.color_text_tertiary'))
      .padding({ left: 8, right: 8, top: 3, bottom: 3 })
      .borderRadius(9)
      .backgroundColor($r('app.color.color_chip_bg'))
  }
  @Builder
  doneGroup(title: string, items: Todo[]) {
    Column({ space: 8 }) {
      Text(`${title} · ${items.length} 条`)
        .fontSize(12)
        .fontColor($r('app.color.color_text_tertiary'))
        .width('100%')
        .padding({ top: 4 })

      ForEach(items, (item: Todo) => {
        this.doneRow(item)
      }, (item: Todo) => item.id)
    }
    .width('100%')
  }
  @Builder
  donePrioPill(label: string, count: number, level: number) {
    Text(`${label} ${count}`)
      .fontSize(11)
      .fontColor(this.donePrioFilter === level ? Color.White
        : (count > 0 ? this.priorityColor(level as Priority) : $r('app.color.color_text_tertiary')))
      .padding({ left: 8, right: 8, top: 3, bottom: 3 })
      .borderRadius(9)
      .backgroundColor(this.donePrioFilter === level ? $r('app.color.color_primary') : $r('app.color.color_chip_bg'))
      .onClick(() => {
        this.donePrioFilter = this.donePrioFilter === level ? -1 : level;
      })
  }
  @Builder
  doneCatPill(label: string, count: number, cat: number) {
    Text(`${label} ${count}`)
      .fontSize(11)
      .fontColor(this.doneCatFilter === cat ? Color.White : (count > 0 ? this.catColor(cat) : $r('app.color.color_text_tertiary')))
      .padding({ left: 8, right: 8, top: 3, bottom: 3 })
      .borderRadius(9)
      .backgroundColor(this.doneCatFilter === cat ? $r('app.color.color_primary') : $r('app.color.color_chip_bg'))
      .onClick(() => {
        this.doneCatFilter = this.doneCatFilter === cat ? -1 : cat;
      })
  }
  @Builder
  doneRow(item: Todo) {
    Stack({ alignContent: Alignment.Center }) {
      if (item.bgImage.length > 0) {
        Image(item.bgImage)
          .width('100%')
          .height(84)
          .objectFit(ImageFit.Cover)
          .draggable(false)
        Column()
          .width('100%')
          .height(84)
          .backgroundColor('#59000000')
      }

      Row({ space: 12 }) {
        Checkbox({ name: item.id, group: 'done' })
          .select(true)
          .selectedColor($r('app.color.color_primary'))
          .width(20)
          .height(20)
          .onChange(() => {
            this.toggleTodo(item.id);
          })

        Column({ space: 3 }) {
          this.highlightedTitle(item.title, item.bgImage.length > 0, true)
          Text(`完成于 ${formatTime(item.completedAt)}`)
            .fontSize(11)
            .fontColor(item.bgImage.length > 0 ? '#EDEDED' : $r('app.color.color_text_tertiary'))
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Text('删除')
          .fontSize(12)
          .fontColor(item.bgImage.length > 0 ? '#FFD7D1' : $r('app.color.color_danger'))
          .padding({ left: 6, right: 2, top: 8, bottom: 8 })
          .onClick(() => {
            this.removeTodo(item.id);
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      .padding({ left: 14, right: 12, top: 10, bottom: 10 })
    }
    .width('100%')
    .borderRadius(12)
    .backgroundColor(item.bgImage.length > 0 ? Color.Transparent : $r('app.color.color_card_bg'))
    .clip(true)
  }
  @Builder
  tabItem(label: string, index: number) {
    Column({ space: 4 }) {
      Text(label)
        .fontSize(12)
        .fontWeight(this.currentTab === index ? FontWeight.Medium : FontWeight.Normal)
        .fontColor(this.currentTab === index ? $r('app.color.color_primary') : $r('app.color.color_text_secondary'))
      Row()
        .width(16)
        .height(3)
        .borderRadius(1.5)
        .backgroundColor(this.currentTab === index ? $r('app.color.color_primary') : Color.Transparent)
    }
    .width('100%')
    .height(56)
    .justifyContent(FlexAlign.Center)
  }

  @Builder
  pendingPage() {
    Column() {
      this.headerBar()
      this.searchBar()
      this.filterBar()
      this.pendingSection()
      if (this.pendingTodos().length > 0) {
        Text('长按任务卡片可拖动排序')
          .fontSize(11)
          .fontColor($r('app.color.color_text_tertiary'))
          .width('100%')
          .padding({ top: 6, bottom: 4 })
      }
      if (this.selIntent === 2) {
        Row() {
          Text(`已选 ${this.selectedIds.length} 项`)
            .fontSize(12)
            .fontColor($r('app.color.color_text_secondary'))
            .layoutWeight(1)

          Text('删除')
            .fontSize(14)
            .fontColor(Color.White)
            .padding({ left: 22, right: 22, top: 10, bottom: 10 })
            .borderRadius(20)
            .backgroundColor(this.selectedIds.length > 0 ? $r('app.color.color_danger') : $r('app.color.color_chip_bg'))
            .opacity(this.selectedIds.length > 0 ? 1 : 0.5)
            .onClick(() => {
              if (this.selectedIds.length > 0) {
                this.deleteSelected();
              }
            })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
        .padding({ top: 8, bottom: 14 })
      }
    }
    .width('100%')
    .height('100%')
    .padding({ left: 16, right: 16 })
    .backgroundColor(this.pageBg())
  }

  @Builder
  donePage() {
    Column({ space: 12 }) {
      Row() {
        Column({ space: 4 }) {
          Text('已完成')
            .fontSize(32)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.color_text_primary'))
          Text(`${this.doneTodos().length} 项已完成`)
            .fontSize(12)
            .fontColor($r('app.color.color_text_secondary'))
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        if (this.doneTodos().length > 0) {
          Text('清除全部')
            .fontSize(12)
            .fontColor($r('app.color.color_danger'))
            .padding({ left: 12, right: 12, top: 7, bottom: 7 })
            .borderRadius(14)
            .backgroundColor($r('app.color.color_chip_bg'))
            .onClick(() => {
              this.clearDone();
            })
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      .padding({ top: 18, bottom: 2 })

      this.searchBar()

      Row({ space: 6 }) {
        Text('优先级')
          .fontSize(11)
          .fontColor($r('app.color.color_text_tertiary'))
          .width(40)
        this.donePrioPill('高', this.doneByPriority(Priority.High), 3)
        this.donePrioPill('中', this.doneByPriority(Priority.Medium), 2)
        this.donePrioPill('低', this.doneByPriority(Priority.Low), 1)
        this.donePrioPill('无', this.doneByPriority(Priority.None), 0)
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Column({ space: 4 }) {
        Text('类型')
          .fontSize(11)
          .fontColor($r('app.color.color_text_tertiary'))
          .width('100%')

        Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start }) {
          ForEach(this.categoryIds(), (c: number) => {
            Row() {
              this.doneCatPill(this.catName(c), this.doneByCategory(c), c)
            }
            .margin({ right: 6, bottom: 4 })
          }, (c: number) => `${c}`)
        }
        .width('100%')
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)

      if (!this.loaded) {
        this.skeletonList(2)
      } else if (this.visibleDoneTodos().length === 0) {
        Column({ space: 8 }) {
          this.emptyArt()

          Text(this.doneTodos().length === 0 ? '还没有完成的任务' : '没有匹配的已完成任务')
            .fontSize(15)
            .fontColor($r('app.color.color_text_secondary'))
          Text(this.doneTodos().length === 0 ? '去「待办」里勾选一件试试' : '试试其他关键词或分类')
            .fontSize(12)
            .fontColor($r('app.color.color_text_tertiary'))

          if (this.doneTodos().length === 0) {
            Text('去待办看看')
              .fontSize(13)
              .fontColor(Color.White)
              .padding({ left: 22, right: 22, top: 10, bottom: 10 })
              .borderRadius(20)
              .backgroundColor($r('app.color.color_primary'))
              .margin({ top: 6 })
              .onClick(() => {
                this.currentTab = 0;
                this.swiperController.changeIndex(0, true);
              })
          } else {
            Button('重置筛选和搜索').onClick(() => {
              this.keyword = '';
              this.doneCatFilter = -1;
              this.donePrioFilter = -1;
            })
          }
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else {
        Scroll() {
          Column({ space: 10 }) {
            if (this.doneGroupItems(0).length > 0) {
              this.doneGroup('今天', this.doneGroupItems(0))
            }
            if (this.doneGroupItems(1).length > 0) {
              this.doneGroup('昨天', this.doneGroupItems(1))
            }
            if (this.doneGroupItems(2).length > 0) {
              this.doneGroup('更早', this.doneGroupItems(2))
            }
          }
          .width('100%')
          .padding({ bottom: 12 })
        }
        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
      }
    }
    .width('100%')
    .height('100%')
    .padding({ left: 16, right: 16 })
    .backgroundColor(this.pageBg())
  }
  @Builder
  editSheet() {
    Column({ space: 12 }) {
      Scroll() {
        Column({ space: 12 }) {
      Row() {
        Text('‹')
          .fontSize(22)
          .fontColor($r('app.color.color_primary'))
          .width(28)
          .height(28)
          .textAlign(TextAlign.Center)
          .onClick(() => {
            this.sheetVisible = false;
          })

        Text(this.sheetMode === 1 ? '新建任务' : '编辑任务')
          .fontSize(16)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.color_text_primary'))
          .layoutWeight(1)

        if (this.sheetMode === 0) {
          Text('复制')
            .fontSize(13)
            .fontColor($r('app.color.color_primary'))
            .padding({ left: 10, right: 8, top: 6, bottom: 6 })
            .onClick(() => {
              const src: Todo[] = this.todos.filter((t: Todo) => t.id === this.editId);
              if (src.length > 0) {
                this.duplicateTodo(src[0]);
              }
            })

          Text('删除')
            .fontSize(13)
            .fontColor($r('app.color.color_danger'))
            .padding({ left: 8, right: 4, top: 6, bottom: 6 })
            .onClick(() => {
              this.deleteEditing();
            })
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      TextInput({ placeholder: '任务内容', text: this.editTitle })
        .placeholderColor($r('app.color.color_text_tertiary'))
        .fontSize(15)
        .fontColor($r('app.color.color_text_primary'))
        .height(44)
        .padding({ left: 14, right: 14 })
        .backgroundColor($r('app.color.color_chip_bg'))
        .borderRadius(12)
        .onChange((value: string) => {
          this.editTitle = value;
        })

      Row({ space: 8 }) {
        Text('优先级')
          .fontSize(12)
          .fontColor($r('app.color.color_text_secondary'))
          .width(48)
        RippleTag({
          label: '无', level: 0, widthValue: 52, active: this.editPriority === Priority.None,
          onTap: () => { this.editPriority = Priority.None; }
        })
        RippleTag({
          label: '低', level: 1, widthValue: 52, active: this.editPriority === Priority.Low,
          onTap: () => { this.editPriority = Priority.Low; }
        })
        RippleTag({
          label: '中', level: 2, widthValue: 52, active: this.editPriority === Priority.Medium,
          onTap: () => { this.editPriority = Priority.Medium; }
        })
        RippleTag({
          label: '高', level: 3, widthValue: 52, active: this.editPriority === Priority.High,
          onTap: () => { this.editPriority = Priority.High; }
        })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Column({ space: 6 }) {
        Text('类型')
          .fontSize(12)
          .fontColor($r('app.color.color_text_secondary'))
          .width('100%')

        Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start }) {
          ForEach(this.categoryIds(), (c: number) => {
            Row() {
              RippleTag({
                label: this.catName(c),
                level: 0,
                widthValue: this.catName(c).length > 2 ? 58 : 46,
                active: this.editCategory === c,
                onTap: () => { this.editCategory = c; }
              })
            }
            .margin({ right: 6, bottom: 6 })
          }, (c: number) => `${c}`)
        }
        .width('100%')
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)

      Row({ space: 8 }) {
        Text('背景')
          .fontSize(12)
          .fontColor($r('app.color.color_text_secondary'))
          .width(48)
        if (this.editBgImage.length > 0) {
          Image(this.editBgImage)
            .width(34)
            .height(34)
            .borderRadius(10)
            .objectFit(ImageFit.Cover)
            .onClick(() => {
              this.pickBackground();
            })
          RippleTag({
            label: '更换', level: -1, widthValue: 56, active: false,
            onTap: () => { this.pickBackground(); }
          })
          RippleTag({
            label: '移除', level: -2, widthValue: 56, active: false,
            onTap: () => { this.editBgImage = ''; }
          })
        } else {
          RippleTag({
            label: '＋ 添加照片', level: -1, widthValue: 96, active: false,
            onTap: () => { this.pickBackground(); }
          })
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Row({ space: 4 }) {
        Text('截止')
          .fontSize(12)
          .fontColor($r('app.color.color_text_secondary'))
          .width(40)
        RippleTag({
          label: '无', level: 0, widthValue: 40, active: this.isDueSelected(-1),
          onTap: () => { this.editDueAt = 0; }
        })
        RippleTag({
          label: '今天', level: 0, widthValue: 44, active: this.isDueSelected(0),
          onTap: () => { this.editDueAt = dueAtInDays(0); }
        })
        RippleTag({
          label: '明天', level: 0, widthValue: 44, active: this.isDueSelected(1),
          onTap: () => { this.editDueAt = dueAtInDays(1); }
        })
        RippleTag({
          label: '3 天', level: 0, widthValue: 44, active: this.isDueSelected(3),
          onTap: () => { this.editDueAt = dueAtInDays(3); }
        })
        RippleTag({
          label: '7 天', level: 0, widthValue: 44, active: this.isDueSelected(7),
          onTap: () => { this.editDueAt = dueAtInDays(7); }
        })
        RippleTag({
          label: this.customDueLabel(), level: 0, widthValue: 56, active: this.isCustomDue(),
          onTap: () => { this.openDatePicker(); }
        })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      if (this.sheetMode === 0 && this.editId.length > 0) {
        Text(this.timelineText())
          .fontSize(11)
          .fontColor($r('app.color.color_text_tertiary'))
          .width('100%')
          .maxLines(2)
      }

        }
        .width('100%')
      }
      .layoutWeight(1)
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)

      Row({ space: 12 }) {
        Column() {
          RippleButton({ label: '取消', primary: false, onTap: () => { this.sheetVisible = false; } })
        }
        .layoutWeight(1)

        Column() {
          RippleButton({
            label: '保存', primary: true,
            disabled: this.editTitle.trim().length === 0,
            onTap: () => { this.saveEdit(); }
          })
        }
        .layoutWeight(1)
      }
      .width('100%')
    }
    .width('100%')
    .height('100%')
    .padding({ left: 20, right: 20, top: 4, bottom: 20 })
  }

  @Builder
  inputBar() {
    Row({ space: 10 }) {
      TextInput({ placeholder: '添加任务…', text: this.draft })
        .placeholderColor($r('app.color.color_text_tertiary'))
        .fontSize(15)
        .fontColor($r('app.color.color_text_primary'))
        .height(48)
        .layoutWeight(1)
        .padding({ left: 16, right: 16 })
        .backgroundColor($r('app.color.color_input_bg'))
        .borderRadius(24)
        .onChange((value: string) => {
          this.draft = value;
        })
        .onSubmit(() => {
          this.addTodo();
        })

      Button('添加')
        .fontSize(15)
        .fontWeight(FontWeight.Medium)
        .fontColor(Color.White)
        .height(48)
        .padding({ left: 22, right: 22 })
        .backgroundColor($r('app.color.color_primary'))
        .borderRadius(24)
        .enabled(this.draft.trim().length > 0)
        .opacity(this.draft.trim().length > 0 ? 1 : 0.4)
        .onClick(() => {
          this.addTodo();
        })
    }
    .width('100%')
    .padding({ top: 10, bottom: 12 })
  }

  @Builder
  pickerRow(item: Todo) {
    Row({ space: 12 }) {
      Row() {
        if (this.pickerSel.indexOf(item.id) >= 0) {
          Text('✓')
            .fontSize(12)
            .fontColor(Color.White)
        }
      }
      .width(22)
      .height(22)
      .borderRadius(11)
      .borderWidth(1.5)
      .borderColor(this.pickerSel.indexOf(item.id) >= 0 ? $r('app.color.color_primary') : $r('app.color.color_text_tertiary'))
      .backgroundColor(this.pickerSel.indexOf(item.id) >= 0 ? $r('app.color.color_primary') : Color.Transparent)
      .justifyContent(FlexAlign.Center)

      Column({ space: 3 }) {
        Text(item.title)
          .fontSize(14)
          .fontColor($r('app.color.color_text_primary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (item.dueAt > 0) {
          Text(dueText(item))
            .fontSize(11)
            .fontColor(this.dueColor(item))
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 10, bottom: 10 })
    .backgroundColor($r('app.color.color_chip_bg'))
    .borderRadius(12)
    .onClick(() => {
      if (this.pickerMode === 1) {
        this.pickerVisible = false;
        this.openEdit(item);
        return;
      }
      this.togglePicker(item.id);
    })
  }

  @Builder
  pickerOverlay() {
    Column() {
      Column()
        .width('100%')
        .layoutWeight(1)
        .backgroundColor('#66000000')
        .onClick(() => {
          this.pickerVisible = false;
        })

      Column({ space: 10 }) {
        Row() {
          Text(this.pickerTitle())
            .fontSize(16)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.color_text_primary'))
            .layoutWeight(1)
          Text('取消')
            .fontSize(13)
            .fontColor($r('app.color.color_text_secondary'))
            .padding({ left: 10, right: 4, top: 6, bottom: 6 })
            .onClick(() => {
              this.pickerVisible = false;
            })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        if (this.pendingTodos().length === 0) {
          Text('没有可操作的任务')
            .fontSize(13)
            .fontColor($r('app.color.color_text_tertiary'))
            .padding(24)
        } else {
          List({ space: 8 }) {
            ForEach(this.pendingTodos(), (item: Todo) => {
              ListItem() {
                this.pickerRow(item)
              }
            }, (item: Todo) => item.id)
          }
          .width('100%')
          .constraintSize({ maxHeight: 320 })
          .scrollBar(BarState.Off)
        }

        if (this.pickerMode > 1) {
          Row({ space: 10 }) {
            Text(`已选 ${this.pickerSel.length} 项`)
              .fontSize(12)
              .fontColor($r('app.color.color_text_secondary'))
              .layoutWeight(1)

            if (this.pickerMode === 3) {
              Text('统一编辑')
                .fontSize(13)
                .fontColor($r('app.color.color_primary'))
                .padding({ left: 16, right: 16, top: 9, bottom: 9 })
                .borderRadius(18)
                .backgroundColor($r('app.color.color_chip_bg'))
                .opacity(this.pickerSel.length > 0 ? 1 : 0.4)
                .onClick(() => {
                  if (this.pickerSel.length > 0) {
                    this.openBatch();
                  }
                })
            }

            Text('删除')
              .fontSize(13)
              .fontColor(Color.White)
              .padding({ left: 20, right: 20, top: 9, bottom: 9 })
              .borderRadius(18)
              .backgroundColor(this.pickerSel.length > 0 ? $r('app.color.color_danger') : $r('app.color.color_chip_bg'))
              .opacity(this.pickerSel.length > 0 ? 1 : 0.4)
              .onClick(() => {
                if (this.pickerSel.length > 0) {
                  this.deletePicked();
                }
              })
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
          .padding({ top: 4 })
        }
      }
      .width('100%')
      .padding({ left: 20, right: 20, top: 16, bottom: 24 })
      .backgroundColor($r('app.color.color_card_bg'))
      .borderRadius({ topLeft: 24, topRight: 24 })
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  batchOverlay() {
    Column() {
      Column()
        .width('100%')
        .layoutWeight(1)
        .backgroundColor('#66000000')
        .onClick(() => {
          this.batchVisible = false;
        })

      Column({ space: 12 }) {
        Text(`统一编辑 ${this.pickerSel.length} 项`)
          .fontSize(16)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.color_text_primary'))

        Row({ space: 6 }) {
          Text('优先级')
            .fontSize(12)
            .fontColor($r('app.color.color_text_secondary'))
            .width(48)
          RippleTag({
            label: '不改', level: 0, widthValue: 50, active: this.batchPriority === -1,
            onTap: () => { this.batchPriority = -1; }
          })
          RippleTag({
            label: '无', level: 0, widthValue: 40, active: this.batchPriority === 0,
            onTap: () => { this.batchPriority = 0; }
          })
          RippleTag({
            label: '低', level: 0, widthValue: 40, active: this.batchPriority === 1,
            onTap: () => { this.batchPriority = 1; }
          })
          RippleTag({
            label: '中', level: 0, widthValue: 40, active: this.batchPriority === 2,
            onTap: () => { this.batchPriority = 2; }
          })
          RippleTag({
            label: '高', level: 0, widthValue: 40, active: this.batchPriority === 3,
            onTap: () => { this.batchPriority = 3; }
          })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        Row({ space: 6 }) {
          Text('截止')
            .fontSize(12)
            .fontColor($r('app.color.color_text_secondary'))
            .width(48)
          RippleTag({
            label: '不改', level: 0, widthValue: 46, active: this.batchDue === -2,
            onTap: () => { this.batchDue = -2; }
          })
          RippleTag({
            label: '无', level: 0, widthValue: 36, active: this.batchDue === -1,
            onTap: () => { this.batchDue = -1; }
          })
          RippleTag({
            label: '今天', level: 0, widthValue: 44, active: this.batchDue === 0,
            onTap: () => { this.batchDue = 0; }
          })
          RippleTag({
            label: '明天', level: 0, widthValue: 44, active: this.batchDue === 1,
            onTap: () => { this.batchDue = 1; }
          })
          RippleTag({
            label: '3 天', level: 0, widthValue: 44, active: this.batchDue === 3,
            onTap: () => { this.batchDue = 3; }
          })
          RippleTag({
            label: '7 天', level: 0, widthValue: 44, active: this.batchDue === 7,
            onTap: () => { this.batchDue = 7; }
          })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        Row({ space: 12 }) {
          Column() {
            RippleButton({ label: '取消', primary: false, onTap: () => { this.batchVisible = false; } })
          }
          .layoutWeight(1)

          Column() {
            RippleButton({ label: '应用', primary: true, onTap: () => { this.applyBatch(); } })
          }
          .layoutWeight(1)
        }
        .width('100%')
        .padding({ top: 4 })
      }
      .width('100%')
      .padding({ left: 20, right: 20, top: 16, bottom: 24 })
      .backgroundColor($r('app.color.color_card_bg'))
      .borderRadius({ topLeft: 24, topRight: 24 })
    }
    .width('100%')
    .height('100%')
  }
  // ---------- 工作台 ----------

  @Builder
  workCol(label: string, index: number) {
    Column() {
      Text(label)
        .fontSize(14)
        .fontWeight(this.workTab === index ? FontWeight.Medium : FontWeight.Normal)
        .fontColor(this.workTab === index ? Color.White : $r('app.color.color_text_secondary'))
    }
    .layoutWeight(1)
    .height(60)
    .borderRadius(14)
    .backgroundColor(this.workTab === index ? $r('app.color.color_primary') : $r('app.color.color_chip_bg'))
    .justifyContent(FlexAlign.Center)
    .onClick(() => {
      this.workTab = index;
    })
  }

  @Builder
  infoRow(label: string, value: string) {
    Row() {
      Text(label)
        .fontSize(13)
        .fontColor($r('app.color.color_text_secondary'))
      Blank()
      Text(value)
        .fontSize(13)
        .fontColor($r('app.color.color_text_primary'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
        .textAlign(TextAlign.End)
    }
    .width('100%')
  }

  @Builder
  statRow(label: string, count: number, color: ResourceColor) {
    Row({ space: 10 }) {
      Row()
        .width(8)
        .height(8)
        .borderRadius(4)
        .backgroundColor(color)
      Text(label)
        .fontSize(13)
        .fontColor($r('app.color.color_text_primary'))
        .layoutWeight(1)
      Text(`${count} 项`)
        .fontSize(12)
        .fontColor($r('app.color.color_text_secondary'))
    }
    .width('100%')
  }

  @Builder
  categoryPanel() {
    Column({ space: 14 }) {
      Column({ space: 10 }) {
        Text('按优先级')
          .fontSize(12)
          .fontColor($r('app.color.color_text_secondary'))
          .width('100%')
        this.statRow('高', this.countByPriority(Priority.High), this.priorityColor(Priority.High))
        this.statRow('中', this.countByPriority(Priority.Medium), this.priorityColor(Priority.Medium))
        this.statRow('低', this.countByPriority(Priority.Low), this.priorityColor(Priority.Low))
        this.statRow('无', this.countByPriority(Priority.None), $r('app.color.color_text_tertiary'))
      }
      .width('100%')
      .padding(16)
      .borderRadius(16)
      .backgroundColor($r('app.color.color_card_bg'))

      Column({ space: 10 }) {
        Text('按类型')
          .fontSize(12)
          .fontColor($r('app.color.color_text_secondary'))
          .width('100%')
        ForEach(this.categoryIds(), (c: number) => {
          this.statRow(this.catName(c), this.countByCategory(c), this.catColor(c))
        }, (c: number) => `${c}`)
      }
      .width('100%')
      .padding(16)
      .borderRadius(16)
      .backgroundColor($r('app.color.color_card_bg'))

      Text('在任务编辑面板里可以设置类型')
        .fontSize(11)
        .fontColor($r('app.color.color_text_tertiary'))

      Blank()
    }
    .width('100%')
    .height('100%')
  }
  @Builder
  accountPanel() {
    Column({ space: 12 }) {
      Text('账号')
        .fontSize(13)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.color_text_primary'))
        .width('100%')

      Column({ space: 14 }) {
        this.infoRow('当前模式', '本地模式')
        this.infoRow('待办数量', `${this.allPendingCount()} 项`)
        this.infoRow('已完成', `${this.doneTodos().length} 项`)
        this.infoRow('数据存储', '设备本地')
        this.infoRow('版本', '1.0.0')
      }
      .width('100%')
      .padding(16)
      .borderRadius(16)
      .backgroundColor($r('app.color.color_card_bg'))

      Column({ space: 8 }) {
        Row({ space: 10 }) {
          Text('导出 JSON')
            .fontSize(13)
            .fontColor($r('app.color.color_primary'))
            .padding({ left: 16, right: 16, top: 9, bottom: 9 })
            .borderRadius(18)
            .backgroundColor($r('app.color.color_chip_bg'))
            .border({ width: 1, color: this.hoverKey === 'json' ? $r('app.color.color_primary') : Color.Transparent })
            .scale(this.hoverKey === 'json' ? { x: 1.04, y: 1.04 } : { x: 1, y: 1 })
            .shadow({ radius: this.hoverKey === 'json' ? 12 : 0, color: '#330A59F7', offsetX: 0, offsetY: 4 })
            .animation({ duration: 130, curve: Curve.EaseOut })
            .onHover((isHover: boolean) => {
              this.hoverKey = isHover ? 'json' : '';
            })
            .onClick(() => {
              this.exportData();
            })

          Text('导出文本')
            .fontSize(13)
            .fontColor($r('app.color.color_primary'))
            .padding({ left: 16, right: 16, top: 9, bottom: 9 })
            .borderRadius(18)
            .backgroundColor($r('app.color.color_chip_bg'))
            .border({ width: 1, color: this.hoverKey === 'text' ? $r('app.color.color_primary') : Color.Transparent })
            .scale(this.hoverKey === 'text' ? { x: 1.04, y: 1.04 } : { x: 1, y: 1 })
            .shadow({ radius: this.hoverKey === 'text' ? 12 : 0, color: '#330A59F7', offsetX: 0, offsetY: 4 })
            .animation({ duration: 130, curve: Curve.EaseOut })
            .onHover((isHover: boolean) => {
              this.hoverKey = isHover ? 'text' : '';
            })
            .onClick(() => {
              this.exportText();
            })
        }
        .width('100%')

        Text(this.exportHint)
          .fontSize(11)
          .fontColor($r('app.color.color_text_tertiary'))
          .width('100%')
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)

      Blank()
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  dayTaskRow(item: Todo) {
    Row({ space: 10 }) {
      Row()
        .width(4)
        .height(24)
        .borderRadius(2)
        .backgroundColor(this.priorityColor(effectivePriority(item)))
      Column({ space: 3 }) {
        Text(item.title)
          .fontSize(13)
          .fontColor(item.done ? $r('app.color.color_text_done') : $r('app.color.color_text_primary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Row({ space: 6 }) {
          Text(this.catName(item.category))
            .fontSize(10)
            .fontColor(this.catColor(item.category))
          Text(item.done ? '已完成' : dueText(item))
            .fontSize(10)
            .fontColor($r('app.color.color_text_tertiary'))
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 10, bottom: 10 })
    .backgroundColor($r('app.color.color_card_bg'))
    .borderRadius(12)
  }

  @Builder
  calendarPanel() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        Text('‹')
          .fontSize(18)
          .fontColor($r('app.color.color_primary'))
          .width(32)
          .height(28)
          .textAlign(TextAlign.Center)
          .borderRadius(14)
          .backgroundColor(this.hoverKey === 'calPrev' ? $r('app.color.color_chip_bg') : Color.Transparent)
          .shadow({ radius: this.hoverKey === 'calPrev' ? 10 : 0, color: '#330A59F7', offsetX: 0, offsetY: 3 })
          .animation({ duration: 120 })
          .onHover((isHover: boolean) => {
            this.hoverKey = isHover ? 'calPrev' : '';
          })
          .onClick(() => {
            this.calMonthOffset = this.calMonthOffset - 1;
            this.calDay = 0;
          })

        Text(`${this.calBase().getFullYear()} 年 ${this.calBase().getMonth() + 1} 月`)
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.color_text_primary'))
          .layoutWeight(1)
          .textAlign(TextAlign.Center)

        Text('›')
          .fontSize(18)
          .fontColor($r('app.color.color_primary'))
          .width(32)
          .height(28)
          .textAlign(TextAlign.Center)
          .borderRadius(14)
          .backgroundColor(this.hoverKey === 'calNext' ? $r('app.color.color_chip_bg') : Color.Transparent)
          .shadow({ radius: this.hoverKey === 'calNext' ? 10 : 0, color: '#330A59F7', offsetX: 0, offsetY: 3 })
          .animation({ duration: 120 })
          .onHover((isHover: boolean) => {
            this.hoverKey = isHover ? 'calNext' : '';
          })
          .onClick(() => {
            this.calMonthOffset = this.calMonthOffset + 1;
            this.calDay = 0;
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Row() {
        ForEach(['日', '一', '二', '三', '四', '五', '六'], (w: string) => {
          Text(w)
            .fontSize(11)
            .fontColor($r('app.color.color_text_tertiary'))
            .layoutWeight(1)
            .textAlign(TextAlign.Center)
        }, (w: string) => w)
      }
      .width('100%')

      Column({ space: 4 }) {
        ForEach(this.calWeeks(), (week: number[], wi: number) => {
          Row() {
            ForEach(week, (day: number, di: number) => {
              Column({ space: 3 }) {
                if (day > 0) {
                  Column() {
                    Text(`${day}`)
                      .fontSize(12)
                      .fontColor(day === this.calDay ? Color.White : (day === this.todayDay() ? $r('app.color.color_primary') : $r('app.color.color_text_primary')))
                  }
                  .width(26)
                  .height(26)
                  .borderRadius(13)
                  .backgroundColor(day === this.calDay ? $r('app.color.color_primary') : Color.Transparent)
                  .justifyContent(FlexAlign.Center)

                  if (this.dueCount(day) > 0) {
                    Row()
                      .width(4)
                      .height(4)
                      .borderRadius(2)
                      .backgroundColor($r('app.color.color_priority_high'))
                  }
                }
              }
              .layoutWeight(1)
              .height(42)
              .justifyContent(FlexAlign.Center)
              .onClick(() => {
                if (day > 0) {
                  this.calDay = day;
                }
              })
            }, (day: number, di: number) => `${wi}-${di}`)
          }
          .width('100%')
        }, (week: number[], wi: number) => `${wi}`)
      }
      .width('100%')
      .padding({ top: 6 })

      if (this.calDay > 0) {
        Text(`${new Date().getMonth() + 1} 月 ${this.calDay} 日的任务`)
          .fontSize(12)
          .fontColor($r('app.color.color_text_secondary'))
          .width('100%')
          .padding({ top: 6, bottom: 2 })

        if (this.dayTasks().length === 0) {
          Text('这天没有任务')
            .fontSize(12)
            .fontColor($r('app.color.color_text_tertiary'))
            .width('100%')
            .padding({ top: 8 })
        } else {
          List({ space: 8 }) {
            ForEach(this.dayTasks(), (item: Todo) => {
              ListItem() {
                this.dayTaskRow(item)
              }
            }, (item: Todo) => item.id)
          }
          .width('100%')
          .layoutWeight(1)
          .scrollBar(BarState.Off)
        }

        Text('＋ 新建当天的任务')
          .fontSize(12)
          .fontColor($r('app.color.color_primary'))
          .padding({ left: 16, right: 16, top: 9, bottom: 9 })
          .borderRadius(18)
          .backgroundColor($r('app.color.color_chip_bg'))
          .onClick(() => {
            this.startCreateOn(this.calDay);
          })
      } else {
        Text('点一个日期，查看当天的任务')
          .fontSize(12)
          .fontColor($r('app.color.color_text_tertiary'))
          .width('100%')
          .padding({ top: 8 })
      }
    }
    .width('100%')
    .height('100%')
  }
  @Builder
  themeCard(mode: number, label: string) {
    Column({ space: 8 }) {
      Column({ space: 6 }) {
        Row()
          .width('55%')
          .height(10)
          .borderRadius(5)
          .backgroundColor(mode === 0 ? '#1B1B1F' : '#F2F2F7')
        Row()
          .width('80%')
          .height(7)
          .borderRadius(4)
          .backgroundColor(mode === 0 ? '#D9D9DE' : '#3A3A3E')
      }
      .width('100%')
      .height(72)
      .padding(12)
      .justifyContent(FlexAlign.Center)
      .alignItems(HorizontalAlign.Start)
      .borderRadius(12)
      .backgroundColor(mode === 0 ? '#FFFFFF' : '#1C1C1E')
      .border({ width: 1, color: $r('app.color.color_divider') })

      Text(label)
        .fontSize(13)
        .fontColor(this.themeMode === mode ? $r('app.color.color_primary') : $r('app.color.color_text_secondary'))
    }
    .layoutWeight(1)
    .padding(10)
    .borderRadius(16)
    .backgroundColor($r('app.color.color_card_bg'))
    .border({ width: 2, color: this.themeMode === mode ? $r('app.color.color_primary') : Color.Transparent })
    .scale(this.hoverKey === `theme${mode}` ? { x: 1.03, y: 1.03 } : { x: 1, y: 1 })
    .shadow({
      radius: this.hoverKey === `theme${mode}` ? 16 : 0,
      color: '#330A59F7',
      offsetX: 0,
      offsetY: 6
    })
    .animation({ duration: 140, curve: Curve.EaseOut })
    .onHover((isHover: boolean) => {
      this.hoverKey = isHover ? `theme${mode}` : '';
    })
    .onClick(() => {
      this.applyTheme(mode, true);
    })
  }

  @Builder
  themePanel() {
    if (this.themeCustom) {
      this.themeCustomPanel()
    } else {
      Column({ space: 12 }) {
        Text('应用背景')
          .fontSize(12)
          .fontColor($r('app.color.color_text_secondary'))
          .width('100%')

        Row({ space: 10 }) {
          this.themeCard(0, '白色')
          this.themeCard(1, '黑色')
          this.customBgCard()
        }
        .width('100%')
        .alignItems(VerticalAlign.Top)

        Text('默认白色；「自定义」可用照片或单色')
          .fontSize(11)
          .fontColor($r('app.color.color_text_tertiary'))
          .width('100%')

        Blank()
      }
      .width('100%')
      .height('100%')
      .alignItems(HorizontalAlign.Start)
    }
  }

  @Builder
  customBgCard() {
    Column({ space: 8 }) {
      Column({ space: 6 }) {
        Text('🖼')
          .fontSize(20)
        Row({ space: 4 }) {
          ForEach(this.themeColors.slice(1, 5), (c: string) => {
            Row()
              .width(10)
              .height(10)
              .borderRadius(5)
              .backgroundColor(c)
          }, (c: string) => c)
        }
      }
      .width('100%')
      .height(72)
      .justifyContent(FlexAlign.Center)
      .borderRadius(12)
      .backgroundColor($r('app.color.color_chip_bg'))

      Text('自定义')
        .fontSize(13)
        .fontColor($r('app.color.color_text_primary'))
    }
    .layoutWeight(1)
    .padding(10)
    .borderRadius(16)
    .backgroundColor($r('app.color.color_card_bg'))
    .border({
      width: 2,
      color: this.themeBgKind > 0 ? $r('app.color.color_primary') : Color.Transparent
    })
    .onClick(() => {
      this.themeCustom = true;
    })
  }

  @Builder
  photoDeckBody() {
    Column({ space: 10 }) {
      if (this.themeBgKind === 2 && this.themeBgValue.length > 0) {
        Image(this.themeBgValue)
          .width('100%')
          .height(70)
          .borderRadius(12)
          .objectFit(ImageFit.Cover)
      }

      Text('本地照片')
        .fontSize(12)
        .fontColor($r('app.color.color_text_primary'))
        .width('100%')
        .height(34)
        .textAlign(TextAlign.Center)
        .borderRadius(17)
        .backgroundColor($r('app.color.color_chip_bg'))
        .onClick(() => {
          this.pickThemePhoto();
        })

      Text('现场拍照')
        .fontSize(12)
        .fontColor($r('app.color.color_text_primary'))
        .width('100%')
        .height(34)
        .textAlign(TextAlign.Center)
        .borderRadius(17)
        .backgroundColor($r('app.color.color_chip_bg'))
        .onClick(() => {
          this.shootThemePhoto();
        })

      if (this.themeBgKind === 2) {
        Text('清除照片')
          .fontSize(12)
          .fontColor($r('app.color.color_danger'))
          .width('100%')
          .height(30)
          .textAlign(TextAlign.Center)
          .onClick(() => {
            this.clearThemeBg();
          })
      }
    }
    .width('100%')
  }

  @Builder
  colorDeckBody() {
    Column({ space: 10 }) {
      Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start }) {
        ForEach(this.themeColors, (c: string) => {
          Row()
            .width(34)
            .height(34)
            .borderRadius(10)
            .backgroundColor(c)
            .border({
              width: 2,
              color: (this.themeBgKind === 1 && this.themeBgValue === c)
                ? $r('app.color.color_primary') : Color.Transparent
            })
            .margin({ right: 8, bottom: 8 })
            .onClick(() => {
              this.applyThemeColor(c);
            })
        }, (c: string) => c)
      }
      .width('100%')

      if (this.themeBgKind === 1) {
        Text('恢复默认白色')
          .fontSize(12)
          .fontColor($r('app.color.color_text_secondary'))
          .width('100%')
          .height(30)
          .textAlign(TextAlign.Center)
          .onClick(() => {
            this.clearThemeBg();
          })
      }
    }
    .width('100%')
  }

  @Builder
  themeDeckCard(index: number, title: string) {
    Column({ space: 10 }) {
      Row() {
        Text(title)
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.color_text_primary'))
        Blank()
        Text(this.themeDeckOpen === index ? '▾' : '›')
          .fontSize(15)
          .fontColor($r('app.color.color_text_tertiary'))
      }
      .width('100%')
      .onClick(() => {
        this.themeDeckOpen = this.themeDeckOpen === index ? -1 : index;
      })

      if (this.themeDeckOpen === index) {
        if (index === 0) {
          this.photoDeckBody()
        } else {
          this.colorDeckBody()
        }
      }
    }
    .width('100%')
    .padding(14)
    .borderRadius(16)
    .backgroundColor($r('app.color.color_card_bg'))
    .shadow({
      radius: this.themeDeckOpen === index ? 18 : 8,
      color: '#14000000',
      offsetX: 0,
      offsetY: this.themeDeckOpen === index ? 10 : 4
    })
    .scale(this.themeDeckOpen === index ? { x: 1, y: 1 } : { x: 0.975, y: 0.975 })
    .margin({ top: index === 0 ? 0 : (this.themeDeckOpen === 0 ? 10 : -14) })
    .zIndex(this.themeDeckOpen === index ? 3 : (index === 0 ? 2 : 1))
    .animation({ duration: 240, curve: Curve.EaseOut })
  }

  @Builder
  themeCustomPanel() {
    Column({ space: 10 }) {
      this.themeDeckCard(0, '照片')
      this.themeDeckCard(1, '其他颜色')

      Text('点卡片展开，再点一下收回')
        .fontSize(11)
        .fontColor($r('app.color.color_text_tertiary'))
        .width('100%')
        .margin({ top: 6 })

      Blank()
    }
    .width('100%')
    .height('100%')
    .alignItems(HorizontalAlign.Start)
  }
  @Builder
  workPage() {
    Column({ space: 12 }) {
      if (this.workDetail === 0) {
        Column({ space: 4 }) {
          Text('工作台')
            .fontSize(32)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.color_text_primary'))
          Text('点进分区进行查看与设置')
            .fontSize(12)
            .fontColor($r('app.color.color_text_secondary'))
        }
        .alignItems(HorizontalAlign.Start)
        .width('100%')
        .padding({ top: 18, bottom: 4 })

        Scroll() {
          Column({ space: 10 }) {
            this.workMenuRow('分类', '按优先级与任务类型查看数量分布', 1)
            this.workMenuRow('日历', '按日期查看当天任务，可翻月', 2)
            this.workMenuRow('背景', '白色 / 黑色 / 自定义照片与颜色', 3)
            this.workMenuRow('账号与数据', '本地数据信息与导出备份', 4)
            this.workMenuRow('统计', '累计任务与完成率', 5)
            this.workMenuRow('关于', '版本、存储位置与说明', 6)
          }
          .width('100%')
          .padding({ bottom: 12 })
        }
        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Off)
      } else {
        Row({ space: 8 }) {
          Text('‹')
            .fontSize(22)
            .fontColor($r('app.color.color_primary'))
            .width(32)
            .height(32)
            .textAlign(TextAlign.Center)
            .borderRadius(16)
            .backgroundColor(this.hoverKey === 'back' ? $r('app.color.color_chip_bg') : Color.Transparent)
            .scale(this.hoverKey === 'back' ? { x: 1.12, y: 1.12 } : { x: 1, y: 1 })
            .shadow({
              radius: this.hoverKey === 'back' ? 12 : 0,
              color: '#330A59F7',
              offsetX: 0,
              offsetY: 3
            })
            .animation({ duration: 130, curve: Curve.EaseOut })
            .onHover((isHover: boolean) => {
              this.hoverKey = isHover ? 'back' : '';
            })
            .onClick(() => {
              if (this.workDetail === 3 && this.themeCustom) {
                this.themeCustom = false;
                return;
              }
              this.workDetail = 0;
            })

          Text(this.workTitle())
            .fontSize(20)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.color_text_primary'))
            .layoutWeight(1)
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
        .padding({ top: 18, bottom: 6 })

        Column() {
          if (this.workDetail === 1) {
            this.categoryPanel()
          } else if (this.workDetail === 2) {
            this.calendarPanel()
          } else if (this.workDetail === 3) {
            this.themePanel()
          } else if (this.workDetail === 4) {
            this.accountPanel()
          } else if (this.workDetail === 5) {
            this.statPanel()
          } else {
            this.aboutPanel()
          }
        }
        .width('100%')
        .layoutWeight(1)
        .padding({ top: 4 })
      }
    }
    .width('100%')
    .height('100%')
    .padding({ left: 16, right: 16 })
    .backgroundColor(this.pageBg())
  }

  private workTitle(): string {
    if (this.workDetail === 1) {
      return '分类';
    }
    if (this.workDetail === 2) {
      return '日历';
    }
    if (this.workDetail === 3) {
      return '背景';
    }
    if (this.workDetail === 4) {
      return '账号与数据';
    }
    if (this.workDetail === 5) {
      return '统计';
    }
    return '关于';
  }

  private completionRate(): number {
    if (this.todos.length === 0) {
      return 0;
    }
    return Math.round(this.doneTodos().length * 100 / this.todos.length);
  }

  @Builder
  workMenuRow(title: string, desc: string, target: number) {
    Row({ space: 12 }) {
      Column({ space: 3 }) {
        Text(title)
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.color_text_primary'))
        Text(desc)
          .fontSize(11)
          .fontColor($r('app.color.color_text_tertiary'))
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Text('›')
        .fontSize(18)
        .fontColor(this.magHot === target ? $r('app.color.color_primary') : $r('app.color.color_text_tertiary'))
    }
    .width('100%')
    .padding(16)
    .borderRadius(16)
    .backgroundColor($r('app.color.color_card_bg'))
    .border({
      width: 1,
      color: this.magHot === target ? $r('app.color.color_primary') : Color.Transparent
    })
    .translate({
      x: this.magHot === target ? this.magTX : 0,
      y: this.magHot === target ? this.magTY : 0
    })
    .scale(this.magHot === target ? { x: 1.015, y: 1.015 } : { x: 1, y: 1 })
    .shadow({
      radius: this.magHot === target ? 18 : 0,
      color: this.magHot === target ? '#330A59F7' : '#00000000',
      offsetX: 0,
      offsetY: this.magHot === target ? 8 : 0
    })
    .animation({ duration: 150, curve: Curve.EaseOut })
    .onAreaChange((oldValue: Area, newValue: Area) => {
      this.magW = newValue.width as number;
    })
    .onHover((isHover: boolean) => {
      if (isHover) {
        this.magHot = target;
      } else if (this.magHot === target) {
        this.magHot = -1;
        this.magTX = 0;
        this.magTY = 0;
      }
    })
    .onMouse((event: MouseEvent) => {
      if (event.action !== MouseAction.Move || this.magHot !== target) {
        return;
      }
      const w: number = this.magW > 0 ? this.magW : 320;
      this.magTX = Math.round(((event.x / w) - 0.5) * 14 * 10) / 10;
      this.magTY = Math.round(((event.y / 70) - 0.5) * 10 * 10) / 10;
    })
    .onClick(() => {
      this.workDetail = target;
    })
  }

  @Builder
  statPanel() {
    Column({ space: 12 }) {
      Column({ space: 10 }) {
        this.statRow('全部任务', this.todos.length, $r('app.color.color_primary'))
        this.statRow('待办中', this.allPendingCount(), $r('app.color.color_priority_medium'))
        this.statRow('已完成', this.doneTodos().length, $r('app.color.color_priority_low'))
      }
      .width('100%')
      .padding(16)
      .borderRadius(16)
      .backgroundColor($r('app.color.color_card_bg'))

      Column({ space: 10 }) {
        Row() {
          Text('完成率')
            .fontSize(12)
            .fontColor($r('app.color.color_text_secondary'))
          Blank()
          Text(`${this.completionRate()}%`)
            .fontSize(13)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.color_primary'))
        }
        .width('100%')

        Progress({ value: this.completionRate(), total: 100, type: ProgressType.Linear })
          .width('100%')
          .height(8)
          .color($r('app.color.color_primary'))

        Text(`共 ${this.todos.length} 条 · 已完成 ${this.doneTodos().length} 条`)
          .fontSize(11)
          .fontColor($r('app.color.color_text_tertiary'))
          .width('100%')
      }
      .width('100%')
      .padding(16)
      .borderRadius(16)
      .backgroundColor($r('app.color.color_card_bg'))

      Blank()
    }
    .width('100%')
    .height('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  aboutPanel() {
    Column({ space: 12 }) {
      Column({ space: 10 }) {
        this.infoRow('应用名称', '待办清单')
        this.infoRow('版本', '1.0.0')
        this.infoRow('数据存储', '应用沙箱 Preferences')
        this.infoRow('背景图片', '应用沙箱 filesDir')
        this.infoRow('联网', '不需要网络')
      }
      .width('100%')
      .padding(16)
      .borderRadius(16)
      .backgroundColor($r('app.color.color_card_bg'))

      Text('任务只保存在本机，卸载应用会一并删除；可在「账号与数据」里导出备份。')
        .fontSize(11)
        .fontColor($r('app.color.color_text_tertiary'))
        .width('100%')

      Blank()
    }
    .width('100%')
    .height('100%')
    .alignItems(HorizontalAlign.Start)
  }
  @Builder
  tabBtn(label: string, index: number) {
    Column({ space: 5 }) {
      Text(label)
        .fontSize(14)
        .fontWeight(FontWeight.Medium)
        .fontColor(Math.abs(this.navPosition() - index) <= 0.5 ? Color.White : $r('app.color.color_text_secondary'))
    }
    .layoutWeight(1)
    .height(48)
    .justifyContent(FlexAlign.Center)
    .scale({ x: Math.abs(this.navPosition() - index) < 0.5 ? 1.08 : 1, y: Math.abs(this.navPosition() - index) < 0.5 ? 1.08 : 1 })
    .animation({ duration: 210, curve: Curve.EaseOut })
    .borderRadius(24).margin(4).onClick(() => { this.goTab(index); })
  }

  private goTab(index: number): void {
    if (index < 0 || index > 2 || index === this.currentTab) {
      return;
    }
    this.currentTab = index;
    this.swiperController.changeIndex(index, true);
  }

  @Builder
  bottomBar() {
    Stack({ alignContent: Alignment.Start }) {
      Row() {
        Row().width('100%').height(46).borderRadius(23)
          .linearGradient({ angle: 115, colors: [['#096B59', 0], ['#13806D', 1]] })
          .shadow({ radius: 8, color: '#33075B49', offsetY: 3 })
      }.width('33.333%').padding({ left: 4, right: 4 })
        .translate({ x: (this.navPosition() * 100).toString() + '%' })
        .animation({ duration: this.sliderPos < 0 ? 300 : 0, curve: Curve.EaseOut }).hitTestBehavior(HitTestMode.None)
      Row().width(154).height(110)
        .radialGradient({ center: ['50%', '50%'], radius: 72, colors: [['#6697FFE1', 0], ['#001EE2B5', 1]] })
        .position({ x: this.navGlowX - 77, y: this.navGlowY - 55 })
        .opacity(this.navLit ? 1 : 0).animation({ duration: this.navLit ? 60 : 260 })
        .hitTestBehavior(HitTestMode.None)
      this.navRing(88)
      this.navRing(57)
      Row() {
        this.tabBtn('待办', 0)
        this.tabBtn('已完成', 1)
        this.tabBtn('工作台', 2)
      }.width('100%')
    }
    .width('100%')
    .height(56)
    .backgroundColor($r('app.color.color_card_bg'))
    .border({ width: { top: 0.5 }, color: $r('app.color.color_divider') })
    .clip(true)
    .onTouch((event: TouchEvent) => { this.touchNav(event); })
    .onAreaChange((oldArea: Area, area: Area) => { this.navWidth = Math.max(1, Number(area.width)); })
    .gesture(
      PanGesture({ direction: PanDirection.Horizontal, distance: 6 })
        .onActionUpdate((event: GestureEvent) => {
          if (event.fingerList.length > 0) {
            this.sliderPos = Math.min(2, Math.max(0, event.fingerList[0].localX * 3 / this.navWidth - 0.5));
          }
        })
        .onActionEnd(() => {
          const dest: number = Math.round(this.navPosition());
          this.sliderPos = -1;
          this.goTab(dest);
        })
        .onActionCancel(() => { this.sliderPos = -1; })
    )
  }
  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      if (this.themeBgKind === 2 && this.themeBgValue.length > 0) {
        Image(this.themeBgValue)
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Cover)
          .draggable(false)
      }

      Column() {
        Swiper(this.swiperController) {
          this.pendingPage()
          this.donePage()
          this.workPage()
        }
        .index(this.currentTab)
        .loop(false)
        .indicator(false)
        .duration(290)
        .curve(Curve.EaseOut)
        .width('100%')
        .layoutWeight(1)
        .onChange((index: number) => {
          this.currentTab = index;
        })

        this.bottomBar()
      }
      .width('100%')
      .height('100%')
      .focusable(true)
      .defaultFocus(true)
      .onAreaChange((oldValue: Area, newValue: Area) => {
        this.magW = (newValue.width as number) - 32;
      })
      .onKeyEvent((event: KeyEvent) => {
        if (event.type === KeyType.Down) {
          let ctrl: boolean = false;
          const state: boolean | undefined = event.getModifierKeyState?.(['ctrl']);
          if (state !== undefined) {
            ctrl = state;
          }
          this.handleKey(event.keyCode, ctrl);
        }
      })

      if (this.undoVisible) {
        Row({ space: 14 }) {
          Text(`已删除 ${this.lastDeleted.length} 项`)
            .fontSize(12)
            .fontColor(Color.White)

          Text('撤销')
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor('#7FB2FF')
            .onClick(() => {
              this.undoDelete();
            })
        }
        .padding({ left: 18, right: 18, top: 10, bottom: 10 })
        .borderRadius(20)
        .backgroundColor('#CC1C1C1E')
        .margin({ bottom: 70 })
        .shadow({ radius: 12, color: '#33000000', offsetY: 4 })
      }

      if (this.pickerVisible) {
        this.pickerOverlay()
      }

      if (this.batchVisible) {
        this.batchOverlay()
      }
      if (this.sheetVisible) {
        Column() {
          this.editSheet()
        }.width('100%').height('100%').backgroundColor($r('app.color.color_page_bg')).zIndex(10)
          .transition(TransitionEffect.translate({ x: '100%' }).animation({ duration: 230, curve: Curve.EaseOut }))
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.rootBg())
  }
}
