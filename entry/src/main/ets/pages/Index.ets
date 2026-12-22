import { TaskExtras } from '../components/TaskExtras';
import { syncTaskServices, clearTaskListener, setFocusAlarm } from '../service/TaskServices';
import { common, ConfigurationConstant } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import {
  Todo, Priority, SortMode, Removed, Habit, Memo, Session, normalizeTodo, Step, CategoryStyle, nextOccurrence, completionCounts,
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
  @State chartDay: number = 0;
  @State peekId: string = '';
  @State cheer: string = '';
  @State pulse: number = 1;
  private cheerTimer: number = -1;
  private pulseTimer: number = -1;
  private celebrate(text: string): void {
    clearTimeout(this.cheerTimer);
    this.getUIContext().animateTo({ duration: 180, curve: Curve.EaseOut }, () => { this.cheer = text; });
    this.cheerTimer = setTimeout(() => {
      this.getUIContext().animateTo({ duration: 230, curve: Curve.EaseOut }, () => { this.cheer = ''; });
    }, 1550);
  }

  private bounce(): void {
    clearTimeout(this.pulseTimer);
    this.pulse = 1.08;
    this.pulseTimer = setTimeout(() => { this.pulse = 1; }, 150);
  }

  private pickChartDay(ts: number): void {
    this.chartDay = this.chartDay === ts ? 0 : ts;
  }

  private isDarkTone(c: string): boolean {
    return ['#37474F','#1B1B1F','#263238','#12584F','#214781','#593D80','#802D57'].includes(c);
  }

  @State editAttachments: string[] = [];
  @State editReminder: number = -1;
  private widgetQueue: string[] = [];
  @State draftBudget: string = '';
  @State habitDraft: string = '';
  @State habitTarget: number = 4;
  @State memoDraft: string = '';
  @State weekView: boolean = false;
  @State weekOffset: number = 0;
  @State chosenDate: number = 0;
  @State draftNote: string = '';
  @State draftPin: boolean = false;
  @State draftStar: boolean = false;
  @State pinClosed: boolean = false;
  @State trash: Removed[] = [];
  @State marked: string[] = [];
  @State habits: Habit[] = [];
  @State sessions: Session[] = [];
  @State memos: Memo[] = [];
  @State importText: string = '';
  @State notice: string = '';

  private snapshot(): Snapshot {
    return { todos: this.todos, sortMode: this.sortMode, trash: this.trash, habits: this.habits, sessions: this.sessions, memos: this.memos };
  }

  private restore(ids: string[]): void {
    const entries = this.trash.filter((r: Removed) => ids.includes(r.task.id) && !this.todos.some((t: Todo) => t.id === r.task.id));
    this.todos = this.todos.concat(entries.map((r: Removed) => r.task));
    this.trash = this.trash.filter((r: Removed) => !ids.includes(r.task.id));
    this.lastDeleted = this.lastDeleted.filter((t: Todo) => !ids.includes(t.id));
    this.undoVisible = this.lastDeleted.length > 0;
    this.marked = [];
    this.persist();
  }

  private emptyTrash(): void {
    this.getUIContext().showAlertDialog({ title: '永久清空回收站？', message: '所有回收站任务将无法恢复。',
      primaryButton: { value: '取消', action: () => {} }, secondaryButton: { value: '清空', action: () => {
        clearTimeout(this.undoTimer);
        this.trash = [];
        this.marked = [];
        this.lastDeleted = [];
        this.undoVisible = false;
        this.persist();
      } } });
  }

  private importTasks(): void {
    try {
      const text = this.importText.trim();
      const data: Todo[] = text.startsWith('[') ? JSON.parse(text) as Todo[] : (JSON.parse(text) as Snapshot).todos;
      if (!Array.isArray(data)) { throw new Error('invalid'); }
      const used: Set<string> = new Set<string>(this.todos.map((t: Todo) => t.id));
      const incoming: Todo[] = [];
      const recover: string[] = [];
      for (const raw of data) {
        if (!raw || typeof raw.id !== 'string' || !raw.id || typeof raw.title !== 'string' || !raw.title.trim() ||
          (raw.note !== undefined && typeof raw.note !== 'string') || (raw.done !== undefined && typeof raw.done !== 'boolean') ||
          (raw.steps !== undefined && (!Array.isArray(raw.steps) || !raw.steps.every((s: Step) => !!s && typeof s.title === 'string' && typeof s.done === 'boolean')))) {
          throw new Error('invalid task');
        }
        if (used.has(raw.id)) { continue; }
        used.add(raw.id);
        if (this.trash.some((r: Removed) => r.task.id === raw.id)) { recover.push(raw.id); continue; }
        const t = normalizeTodo(raw);
        t.bgImage = '';
        t.attachments = [];
        t.reminderMinutes = -1;
        if (![t.createdAt,t.updatedAt,t.completedAt,t.dueAt,t.orderIndex,t.priority,t.category,t.repeat ?? 0,t.budget ?? 0].every((v: number) => Number.isFinite(v)) ||
          !Array.isArray(t.tagIds) || !t.tagIds.every((v: string) => typeof v === 'string')) { throw new Error('invalid data'); }
        incoming.push(t);
      }
      if (!incoming.length && !recover.length) { this.notice = '没有新增任务，同 ID 不覆盖'; return; }
      this.getUIContext().showAlertDialog({ title: '合并任务备份', message: '新增 ' + incoming.length + ' 项，恢复 ' + recover.length + ' 项。已有任务不覆盖，不导入外部媒体。',
        primaryButton: { value: '取消', action: () => {} }, secondaryButton: { value: '合并', action: () => {
          this.todos = this.todos.concat(incoming);
          this.restore(recover);
          this.importText = '';
          this.notice = '已合并任务';
        } } });
    } catch (e) { this.notice = '备份格式错误，未导入任何任务'; }
  }

  private setFlag(item: Todo, pin: boolean): void {
    this.todos = this.todos.map((t: Todo) => {
      if (item.id !== t.id) { return t; }
      const updated = withOrder(t, t.orderIndex);
      if (pin) { updated.pinned = !t.pinned; this.pinClosed = false; } else { updated.starred = !t.starred; }
      return updated;
    });
    this.persist();
  }

  @State draftSteps: Step[] = [];
  @State stepName: string = '';
  @State draftPeriod: number = 0;
  @State expanded: string = '';
  @State finishing: string[] = [];
  @State styles: CategoryStyle[] = [];
  @State customId: number = 1;
  @State customName: string = '';
  @State customIcon: string = '◆';
  @State customColor: string = '#187967';
  @State styleHint: string = '';
  @State focusId: string = '';
  @State seconds: number = 1500;
  @State minutes: number = 25;
  @State running: boolean = false;
  private stopAt: number = 0;
  private alarm: number = -1;
  private periods: string[] = ['不重复', '每天', '每周', '每月'];
  private icons: string[] = ['◆', '★', '✿', '●', '☀', '♥'];
  private tones: string[] = ['#187967', '#3465BB', '#BF4A63', '#9452BA', '#B76622', '#4B7F2E'];

  private setStyle(id: number): void {
    this.customId = id;
    const style = this.styles.find((s: CategoryStyle) => s.id === id);
    this.customName = style ? style.name : this.catName(id);
    this.customIcon = style ? style.icon : this.icons[0];
    this.customColor = style ? style.color : this.tones[0];
    this.styleHint = '';
  }

  private async commitStyle(reset: boolean): Promise<void> {
    const name: string = this.customName.trim();
    if (!reset && !name.length) { this.styleHint = '请输入名称'; return; }
    const id: number = this.customId;
    const values = this.styles.filter((s: CategoryStyle) => s.id !== id);
    if (!reset) {
      const style: CategoryStyle = { id: id, name: name, icon: this.customIcon, color: this.customColor };
      values.push(style);
    }
    try {
      await this.repo.saveStyles(values);
      this.styles = values;
      this.setStyle(id);
      this.styleHint = reset ? '已恢复默认' : '已保存';
    } catch (e) { this.styleHint = '无法保存，请重试'; }
  }

  private tick(): void {
    this.seconds = Math.max(0, Math.ceil((this.stopAt - Date.now()) / 1000));
    if (this.seconds === 0) {
      clearInterval(this.alarm);
      this.running = false;
      if (this.minutes !== 5) {
        const task = this.todos.find((t: Todo) => t.id === this.focusId);
        const record: Session = { at: this.stopAt, task: task ? task.id : '', title: task ? task.title : '自由专注', minutes: this.minutes };
        this.sessions = [record].concat(this.sessions);
        this.persist();
      }
      try {
        this.getUIContext().getPromptAction().showToast({ message: this.minutes === 5 ? '休息结束' : '本轮专注完成，休息一下吧' });
      } catch (e) { console.warn('无法显示计时提示'); }
    }
  }

  private resetTimer(minutes: number): void {
    clearInterval(this.alarm);
    setFocusAlarm(this.appContext, 0, false);
    this.minutes = minutes;
    this.seconds = minutes * 60;
    this.running = false;
  }

  private toggleTimer(): void {
    if (this.running) {
      clearInterval(this.alarm);
      this.running = false;
      this.tick();
      setFocusAlarm(this.appContext, 0, false);
      return;
    }
    if (!this.seconds) { this.resetTimer(this.minutes); }
    this.stopAt = Date.now() + this.seconds * 1000;
    this.running = true;
    setFocusAlarm(this.appContext, this.stopAt, this.minutes === 5);
    this.alarm = setInterval(() => { this.tick(); }, 500);
  }

  aboutToDisappear(): void {
    clearInterval(this.alarm);
    this.appContext?.eventHub.off('widgetToggle');
    clearTaskListener();
    clearTimeout(this.navTimer);
    clearTimeout(this.pulseTimer);
    clearTimeout(this.cheerTimer);
  }

  private pushStep(): void {
    if (!this.stepName.trim()) { return; }
    const step: Step = { title: this.stepName.trim(), done: false };
    this.draftSteps = this.draftSteps.concat([step]);
    this.stepName = '';
  }

  private stepCount(item: Todo): number {
    return (item.steps ?? []).filter((s: Step) => s.done).length;
  }

  private flipStep(id: string, i: number): void {
    this.todos = this.todos.map((t: Todo) => {
      if (t.id !== id) { return t; }
      const updated = withOrder(t, t.orderIndex);
      updated.steps = (t.steps ?? []).map((s: Step, n: number): Step => {
        return { title: s.title, done: n === i ? !s.done : s.done };
      });
      return updated;
    });
    this.persist();
  }

  private edited(item: Todo, title: string): Todo {
    const updated = withEdited(item, title, this.editPriority, this.editBgImage, this.editDueAt, this.editCategory);
    updated.attachments = this.editAttachments.slice();
    updated.reminderMinutes = this.editReminder;
    updated.budget = Math.max(0, Math.min(9999, Number(this.draftBudget) || 0));
    updated.note = this.draftNote.trim();
    updated.pinned = this.draftPin;
    updated.starred = this.draftStar;
    updated.steps = this.draftSteps.slice();
    updated.repeat = this.draftPeriod;
    if (item.dueAt !== this.editDueAt || item.repeat !== this.draftPeriod) { updated.anchorDay = 0; }
    return updated;
  }
  @State sortMode: SortMode = SortMode.Auto;
  @State draft: string = '';
  @State doneExpanded: boolean = true;
  @State dragTitle: string = '';
  @State draggingId: string = '';
  @State lastDeleted: Todo[] = [];
  @State undoVisible: boolean = false;
  @State loaded: boolean = false;
  @State dateScope: number = 0;

  private dueMatch(item: Todo, scope: number): boolean {
    if (scope === 0) { return true; }
    if (item.dueAt <= 0) { return scope === 4; }
    const d: number = daysLeft(item.dueAt);
    if (scope === 5) { return d <= 0; }
    if (scope === 1) { return d < 0; }
    if (scope === 2) { return d === 0; }
    return scope === 3 && d >= 1 && d <= 7;
  }

  private scopeCount(scope: number): number {
    return this.todos.filter((t: Todo) => !t.done && this.dueMatch(t, scope)).length;
  }

  private readShortcut(text: string): string {
    if (this.sheetMode !== 1 || this.editDueAt > 0) { return text; }
    const hit: RegExpMatchArray | null = text.match(/^(.+?)\s+[@＠](今天|明天|后天)$/);
    if (hit === null) { return text; }
    this.editDueAt = dueAtInDays(['今天', '明天', '后天'].indexOf(hit[2]));
    return hit[1].trim();
  }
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
  private themeColors: string[] = ['#F5F6F8','#FFD3A6','#BCE9B3','#B4D6FF','#D9C1F5','#FFC3D6','#FFEC97','#AAEAF1',
    '#C4CBD5','#37474F','#1B1B1F','#263238','#85DCC1','#82C5FB','#BCA4EF','#F59DBA','#FFB482','#FFDA68','#AEDB7F',
    '#79DAE5','#12584F','#214781','#593D80','#802D57'];
  private themeNames: string[] = ['雾白','奶杏','浅绿','淡蓝','浅紫','樱粉','浅黄','冰蓝','银灰','岩灰','墨黑','青灰',
    '薄荷','天蓝','香芋','玫粉','蜜橙','柠黄','青柠','湖蓝','松绿','靛蓝','葡萄','莓红'];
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
    context.eventHub.on('widgetToggle', (id: string) => {
      if (!this.loaded) { this.widgetQueue.push(id); return; }
      if (this.todos.some((t: Todo) => t.id === id && !t.done)) { this.toggleTodo(id); }
    });
    this.repo.init(context)
      .then(() => this.repo.loadStyles())
      .then((values: CategoryStyle[]) => {
        this.styles = values;
        return this.repo.loadTheme();
      })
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
        if (this.themeBgKind === 1) { this.applyTheme(this.isDarkTone(value) ? 1 : 0, false); }
        return this.repo.load();
      })
      .then((snapshot: Snapshot) => {
        this.sortMode = snapshot.sortMode;
        this.todos = snapshot.todos;
        this.trash = (snapshot.trash ?? []).filter((r: Removed) => Date.now() - r.at < 30 * 86400000);
        this.habits = snapshot.habits ?? [];
        this.memos = snapshot.memos ?? [];
        this.sessions = snapshot.sessions ?? [];
        if (this.trash.length !== (snapshot.trash ?? []).length) { this.repo.save(this.snapshot()).catch(() => { this.notice = '回收站未保存'; }); }

        this.loaded = true;
        syncTaskServices(this.appContext, this.todos);
        this.widgetQueue.forEach((id: string) => {
          if (this.todos.some((t: Todo) => t.id === id && !t.done)) { this.toggleTodo(id); }
        });
        this.widgetQueue = [];
      })
      .catch((err: Error) => {
        console.error(`${TAG} 初始化失败: ${err.message}`);
        this.loaded = true;
      });
  }

  // ---------- 数据计算 ----------

  /** 待办列表：筛选 → 排序（Auto 按创建时间正序，Manual 按拖拽序号） */
  private pendingTodos(showAll: boolean = false): Todo[] {
    let list: Todo[] = this.todos.filter((item: Todo) => !item.done);
    if (this.dateScope > 0) {
      list = list.filter((t: Todo) => this.dueMatch(t, this.dateScope));
    }
    const kw: string = this.keyword.trim().toLowerCase();
    if (kw.length > 0) {
      list = list.filter((item: Todo) => item.title.toLowerCase().includes(kw) || item.note.toLowerCase().includes(kw) || (item.steps ?? []).some((s: Step) => s.title.toLowerCase().includes(kw)));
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
    const normal = list.filter((t: Todo) => !t.pinned);
    return this.pinClosed && !showAll ? normal : list.filter((t: Todo) => t.pinned).concat(normal);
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
      list = list.filter((item: Todo) => item.title.toLowerCase().includes(kw) || item.note.toLowerCase().includes(kw) || (item.steps ?? []).some((s: Step) => s.title.toLowerCase().includes(kw)));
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
    if (!this.loaded) { return; }
    this.bounce();
    const snapshot = this.snapshot();
    this.repo.save(snapshot).then(() => {
      syncTaskServices(this.appContext, this.todos);
    }).catch((err: Error) => {
      this.notice = '未保存，请先导出任务备份';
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
    const item = this.todos.find((t: Todo) => t.id === id);
    if (!item || this.finishing.includes(id)) { return; }
    if (item.done) {
      this.todos = this.todos.map((t: Todo) => t.id === id ? withDone(t, false) : t);
      this.persist();
      return;
    }
    this.finishing = this.finishing.concat([id]);
    setTimeout(() => {
      const current = this.todos.find((t: Todo) => t.id === id);
      if (current && !current.done) {
        const result = this.todos.map((t: Todo) => t.id === id ? withDone(t, true) : t);
        if (current.repeat && !result.some((t: Todo) => t.previousId === id) &&
          !this.trash.some((r: Removed) => r.task.previousId === id)) {
          const order = result.reduce((a: number, t: Todo) => Math.max(a, t.orderIndex), -1);
          const next = nextOccurrence(current, order + 1, Date.now());
          next.bgImage = copyBgImage(current.bgImage);
          result.push(next);
        }
        this.getUIContext().animateTo({ duration: 180, curve: Curve.EaseOut }, () => { this.todos = result; });
        if (!result.some((t: Todo) => !t.done)) { this.celebrate('✦   全部完成！   ✦'); }
        this.persist();
      }
      this.finishing = this.finishing.filter((x: string) => x !== id);
    }, 230);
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
    const style = this.styles.find((s: CategoryStyle) => s.id === c);
    if (style) { return style.icon + ' ' + style.name; }
    const names: string[] = ['未分类', '日常', '学习', '工作', '其他', '健康', '财务', '购物', '家庭', '娱乐', '出行'];
    if (c >= 0 && c < names.length) {
      return names[c];
    }
    return '未分类';
  }

  private catColor(c: number): ResourceColor {
    const style = this.styles.find((s: CategoryStyle) => s.id === c);
    if (style) { return style.color; }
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
    return Color.Transparent;
  }

  private rootBg(): ResourceColor {
    return this.themeBgKind === 1 ? this.themeBgValue : $r('app.color.color_page_bg');
  }

  private applyThemeColor(color: string): void {
    this.themeBgKind = 1;
    this.themeBgValue = color;
    this.applyTheme(this.isDarkTone(color) ? 1 : 0, false);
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
      const changed = withEdited(item, item.title, p, item.bgImage, d, item.category);
      if (d !== item.dueAt) { changed.anchorDay = 0; }
      return changed;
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
    this.editAttachments = [];
    this.editReminder = -1;
    this.draftBudget = '';
    this.draftNote = '';
    this.draftPin = false;
    this.draftStar = false;
    this.draftSteps = [];
    this.stepName = '';
    this.draftPeriod = 0;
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
    this.editAttachments = [];
    this.editReminder = -1;
    this.draftBudget = '';
    this.draftNote = '';
    this.draftPin = false;
    this.draftStar = false;
    this.draftSteps = [];
    this.stepName = '';
    this.draftPeriod = 0;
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
    this.trash = items.map((t: Todo): Removed => { return { task: t, at: Date.now() }; }).concat(this.trash);
    this.lastDeleted = this.lastDeleted.concat(items);
    this.undoVisible = true;
    this.undoTimer = setTimeout(() => {
      this.undoVisible = false;
      this.lastDeleted = [];
    }, 5000);
  }

  private undoDelete(): void {
    if (this.lastDeleted.length === 0) {
      return;
    }
    clearTimeout(this.undoTimer);
    this.restore(this.lastDeleted.map((t: Todo) => t.id));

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

  private clock(ts: number): string {
    const d = new Date(ts);
    return pad2(d.getHours()) + ':' + pad2(d.getMinutes());
  }

  private pickTime(): void {
    const d = new Date(this.editDueAt || Date.now());
    this.getUIContext().showTimePickerDialog({ selected: d, useMilitaryTime: true,
      onAccept: (v: TimePickerResult) => {
        d.setHours(v.hour ?? 0, v.minute ?? 0, 0, 0);
        this.editDueAt = d.getTime();
      } });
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
    this.editAttachments = item.attachments?.slice() ?? [];
    this.editReminder = item.reminderMinutes ?? -1;
    this.draftBudget = item.budget ? item.budget.toString() : '';
    this.draftNote = item.note;
    this.draftPin = !!item.pinned;
    this.draftStar = !!item.starred;
    this.draftSteps = (item.steps ?? []).slice();
    this.stepName = '';
    this.draftPeriod = item.repeat ?? 0;
    this.editPriority = item.priority;
    this.editBgImage = item.bgImage;
    this.editDueAt = item.dueAt;
    this.editCategory = item.category;
    this.sheetVisible = true;
  }

  private saveEdit(): void {
    this.pushStep();
    const title: string = this.readShortcut(this.editTitle.trim());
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
      this.todos = this.todos.concat([this.edited(base, title)]);
    } else {
      this.todos = this.todos.map((item: Todo) => item.id === this.editId ? this.edited(item, title) : item);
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
      category: item.category,
      attachments: item.attachments?.slice(), reminderMinutes: item.reminderMinutes, budget: item.budget,
      steps: (item.steps ?? []).slice(), repeat: item.repeat, anchorDay: item.anchorDay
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
      message: '删除后可在 5 秒内撤销，确定继续吗？',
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

    // Keep hidden tasks in their previous slots when a filter is active.
    const pending = this.todos.filter((t: Todo) => !t.done);
    pending.sort((a: Todo, b: Todo) => this.sortMode === SortMode.Manual ? a.orderIndex - b.orderIndex : a.createdAt - b.createdAt);
    const visible: Set<string> = new Set<string>(list.map((t: Todo) => t.id));
    let slot = 0;
    this.todos = pending.map((t: Todo, i: number) => withOrder(visible.has(t.id) ? list[slot++] : t, i))
      .concat(this.todos.filter((t: Todo) => t.done));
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
            .scale({ x: this.pulse, y: this.pulse }).animation({ duration: 145, curve: Curve.EaseOut })
          Text(`已完成 ${this.todos.length - this.allPendingCount()} / ${this.todos.length} 项`).fontSize(12).fontColor('#D4F1E8')
          Progress({ value: this.completionRate(), total: 100, type: ProgressType.Linear })
            .width('96%').height(6).color('#B2F4CB').backgroundColor('#487E76')
            .animation({ duration: 280, curve: Curve.EaseOut })
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        Button(this.dateScope === 5 ? '取消到期筛选' : `今日及逾期 · ${this.dueCountNow()}`)
          .fontSize(13).height(40).backgroundColor(this.dateScope === 5 ? '#FFE2A1' : '#DAF6EA').fontColor('#10473F')
          .onClick(() => { this.dateScope = this.dateScope === 5 ? 0 : 5; })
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
        if (value === PriorityFilter.All) { this.dateScope = 0; }
      })
  }

  @Builder
  searchBar() {
    Row({ space: 8 }) {
      Text('🔍')
        .fontSize(13)
      TextInput({ placeholder: '搜索标题、备注或子任务', text: this.keyword })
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
  scopeButton(label: string, scope: number) {
    Row({ space: 3 }) {
      Text(label).fontSize(12).fontColor(this.dateScope === scope ? Color.White : $r('app.color.color_text_secondary'))
      Text(this.scopeCount(scope).toString()).fontSize(14).fontWeight(FontWeight.Bold)
        .fontColor(this.dateScope === scope ? Color.White : (scope === 1 ? $r('app.color.color_danger') : $r('app.color.color_primary')))
    }.layoutWeight(scope === 3 ? 1.35 : (scope === 4 ? 1.15 : 1)).height(44).borderRadius(13)
      .justifyContent(FlexAlign.Center)
      .backgroundColor(this.dateScope === scope ? '#115B50' : $r('app.color.color_card_bg'))
      .animation({ duration: 160, curve: Curve.EaseOut })
      .onClick(() => { this.dateScope = this.dateScope === scope ? 0 : scope; })
  }

  @Builder
  filterBar() {
    Row({ space: 5 }) {
      this.scopeButton('逾期', 1)
      this.scopeButton('今天', 2)
      this.scopeButton('未来7天', 3)
      this.scopeButton('未排期', 4)
    }.width('100%').margin({ top: 8 })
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
            .select(this.finishing.includes(item.id))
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
          this.highlightedTitle(item.title, item.bgImage.length > 0, this.finishing.includes(item.id))
          if (item.note) {
            Text(item.note).fontSize(12).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
              .fontColor(item.bgImage ? Color.White : $r('app.color.color_text_secondary'))
          }
          Row({ space: 6 }) {
            Text((item.repeat ? '↻ ' : '') + (item.category > 0 ? this.catName(item.category) : formatTime(item.createdAt)))
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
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
              Text(dueText(item) + ' ' + this.clock(item.dueAt))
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

        Text(item.starred ? '★' : (item.pinned ? '↑' : '•••'))
          .width(44).height(44).textAlign(TextAlign.Center)
          .onTouch((event: TouchEvent) => {
            if (event.type === TouchType.Down) { this.suppressRowClick = true; }
            else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
              setTimeout(() => { this.suppressRowClick = false; }, 220);
            }
          })
          .bindMenu([{ value: this.peekId === item.id ? '收起详情' : '展开详情', action: () => {
            this.getUIContext().animateTo({ duration: 220, curve: Curve.EaseOut }, () => { this.peekId = this.peekId === item.id ? '' : item.id; });
          } }, { value: item.pinned ? '取消置顶' : '置顶', action: () => { this.setFlag(item, true); } },
            { value: item.starred ? '取消收藏' : '收藏', action: () => { this.setFlag(item, false); } },
            { value: '编辑', action: () => { this.openEdit(item); } },
            { value: '移至回收站', action: () => { this.removeTodo(item.id); } }])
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
  swipeKey(item: Todo, complete: boolean) {
    Button(complete ? '✓ 完成' : '删除').height(52).width(78).fontSize(14)
      .backgroundColor(complete ? '#096B59' : '#B43242')
      .onClick(() => {
        if (complete) { this.toggleTodo(item.id); } else { this.removeTodo(item.id); }
      })
  }

  @Builder
  stepList(item: Todo) {
    Column({ space: 4 }) {
      Row({ space: 8 }) {
        Text((this.expanded === item.id ? '▾ ' : '› ') + '子任务 ' + this.stepCount(item) + '/' + (item.steps ?? []).length)
          .fontSize(13).fontColor($r('app.color.color_text_primary'))
        Progress({ value: this.stepCount(item), total: (item.steps ?? []).length, type: ProgressType.Linear })
          .layoutWeight(1).color($r('app.color.color_primary'))
      }.width('100%').height(40).onClick(() => { this.getUIContext().animateTo({ duration: 220, curve: Curve.EaseOut }, () => { this.expanded = this.expanded === item.id ? '' : item.id; }); })
      if (this.expanded === item.id) {
        ForEach(item.steps ?? [], (s: Step, n: number) => {
          Row({ space: 10 }) {
            Text(s.done ? '✓' : '○').fontColor($r('app.color.color_primary'))
            Text(s.title).layoutWeight(1).fontSize(14).fontColor($r('app.color.color_text_primary'))
              .decoration({ type: s.done ? TextDecorationType.LineThrough : TextDecorationType.None })
          }.width('100%').constraintSize({ minHeight: 40 }).onClick(() => { this.flipStep(item.id, n); })
        }, (s: Step, n: number) => n + ':' + s.title + s.done)
      }
    }.width('100%').padding({ left: 16, right: 16 }).backgroundColor($r('app.color.color_card_bg')).borderRadius(14)
  }

  @Builder
  pendingSection() {
    if (!this.loaded) {
      this.skeletonList(3)
    } else if (this.pinClosed && !this.pendingTodos().length && this.pendingTodos(true).length) {
      Text('置顶已折叠，点击上方展开').fontColor($r('app.color.color_text_secondary')).layoutWeight(1)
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
              this.dateScope = 0;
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
            Column({ space: 2 }) {
              this.todoRow(item)
              if (this.peekId === item.id) {
                Column({ space: 6 }) {
                  Text(item.title).fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.color_text_primary'))
                  Text(item.note || '未填写备注').fontSize(14).fontColor($r('app.color.color_text_secondary'))
                  Text(this.periods[item.repeat ?? 0] + ' · ' + (item.dueAt ? this.formatFull(item.dueAt) : '未排期') + ' · 预算 ' + (item.budget ?? 0) + ' 分')
                    .fontSize(12).fontColor($r('app.color.color_text_secondary'))
                }.alignItems(HorizontalAlign.Start).width('100%').padding(14).borderRadius(14).backgroundColor($r('app.color.color_card_bg'))
                  .transition(TransitionEffect.OPACITY.combine(TransitionEffect.translate({ y: -6 })))
                  .onClick(() => { this.peekId = ''; })
              }
              if ((item.steps ?? []).length > 0) { this.stepList(item) }
            }.width('100%')
          }
          .swipeAction({ start: { builder: () => { this.swipeKey(item, true); } },
            end: { builder: () => { this.swipeKey(item, false); } }, edgeEffect: SwipeEdgeEffect.Spring })
          .enabled(!this.finishing.includes(item.id))
          .scale(this.finishing.includes(item.id) ? { x: 0.96, y: 0.92 } : this.dragScale(item))
          .opacity(this.finishing.includes(item.id) ? 0.5 : (this.draggingId === item.id ? 0.55 : 1))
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
      if (this.pendingTodos(true).some((t: Todo) => t.pinned)) {
        Text((this.pinClosed ? '› ' : '▾ ') + '置顶 · ' + this.pendingTodos(true).filter((t: Todo) => t.pinned).length)
          .fontColor($r('app.color.color_primary')).width('100%').height(36)
          .onClick(() => { this.pinClosed = !this.pinClosed; })
      }
      this.pendingSection()
      if (this.pendingTodos().length > 0) {
        Text('右滑显示完成 · 左滑显示删除 · 长按排序')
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
  stepEditor() {
    Row({ space: 5 }) {
      Text('重复').fontSize(12).fontColor($r('app.color.color_text_secondary'))
      ForEach(this.periods, (label: string, i: number) => {
        Button(label).fontSize(12).height(36).layoutWeight(1).padding(0)
          .backgroundColor(this.draftPeriod === i ? '#096B59' : $r('app.color.color_chip_bg'))
          .fontColor(this.draftPeriod === i ? Color.White : $r('app.color.color_text_primary'))
          .onClick(() => { this.draftPeriod = i; })
      })
    }.width('100%')
    if (this.draftPeriod > 0) {
      Text('完成时按原截止日生成下一期；未排期则从完成日算起。').fontSize(12).fontColor($r('app.color.color_text_secondary'))
    }
    Row({ space: 8 }) {
      TextInput({ text: this.stepName, placeholder: '添加子任务' }).layoutWeight(1).maxLength(80)
        .onChange((v: string) => { this.stepName = v; }).onSubmit(() => { this.pushStep(); })
      Button('添加').enabled(this.stepName.trim().length > 0).onClick(() => { this.pushStep(); })
    }.width('100%')
    ForEach(this.draftSteps, (s: Step, i: number) => {
      Row() {
        Text((s.done ? '✓ ' : '○ ') + s.title).layoutWeight(1).fontColor($r('app.color.color_text_primary'))
        Button('移除').fontSize(12).onClick(() => { this.draftSteps = this.draftSteps.filter((v: Step, n: number) => n !== i); })
      }.width('100%')
    }, (s: Step, i: number) => i + ':' + s.title + s.done)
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

      TextInput({ placeholder: this.sheetMode === 1 ? '任务内容，如：交报告 @明天' : '任务内容', text: this.editTitle })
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

      TextArea({ text: this.draftNote, placeholder: '备注（可搜索）' }).height(78).onChange((v: string) => { this.draftNote = v; })
      Row({ space: 8 }) {
        Button(this.draftPin ? '已置顶' : '置顶').backgroundColor(this.draftPin ? '#096B59' : '#526674').onClick(() => { this.draftPin = !this.draftPin; })
        Button(this.draftStar ? '★ 已收藏' : '☆ 收藏').backgroundColor(this.draftStar ? '#925617' : '#526674').onClick(() => { this.draftStar = !this.draftStar; })
      }
      Row({ space: 8 }) {
        Button(this.editDueAt ? '时间 · ' + this.clock(this.editDueAt) : '设定具体时间').fontSize(13).onClick(() => { this.pickTime(); })
        TextInput({ text: this.draftBudget, placeholder: '预算（分钟）' }).layoutWeight(1).type(InputType.Number).maxLength(4)
          .onChange((v: string) => { this.draftBudget = v; })
      }.width('100%')
      TaskExtras({ attachments: $editAttachments, reminder: $editReminder })
      if (this.editReminder >= 0 && !this.editDueAt) {
        Text('请设置截止日期和时间后启用提醒').fontColor($r('app.color.color_danger')).fontSize(13)
      }
      this.stepEditor()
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
    Row({ space: 8 }) {
      Button('月历').backgroundColor(!this.weekView ? '#096B59' : '#597171').onClick(() => { this.weekView = false; })
      Button('周历').backgroundColor(this.weekView ? '#096B59' : '#597171').onClick(() => {
        this.weekView = true;
        this.weekOffset = 0;
        this.chosenDate = dayStart(Date.now());
      })
    }.margin({ bottom: 8 })
    if (this.weekView) { this.weekPanel() } else {
      Column() { this.monthPanel() }.width('100%').layoutWeight(1)
    }
  }

  @Builder
  monthPanel() {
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
      this.themeDeckOpen = this.themeBgKind === 2 ? 0 : 1;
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
        ForEach(this.themeColors, (c: string, i: number) => {
          Text(this.themeNames[i]).fontSize(12).fontColor(this.isDarkTone(c) ? Color.White : '#182327').textAlign(TextAlign.Center)
            .width('21%')
            .height(40)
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
    Scroll() {
    Column({ space: 10 }) {
      this.themeDeckCard(0, '照片')
      this.themeDeckCard(1, '其他颜色')

      Text('点卡片展开，再点一下收回')
        .fontSize(11)
        .fontColor($r('app.color.color_text_tertiary'))
        .width('100%')
        .margin({ top: 6 })

    }.width('100%').alignItems(HorizontalAlign.Start)
    }.width('100%').height('100%')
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
            this.workMenuRow('习惯打卡', '每周目标 · 点击打卡', 12)
            this.workMenuRow('随手记', '按时间记录 · 一键转任务', 13)
            this.workMenuRow('我的收藏', '已加星任务与快捷编辑', 9)
            this.workMenuRow('回收站', '保留 30 天 · 批量恢复或清空', 10)
            this.workMenuRow('任务备份', '复制 JSON · 粘贴合并恢复', 11)
            this.workMenuRow('今日专注', '选择任务 · 番茄钟与休息', 7)
            this.workMenuRow('自定义分类', '编辑名称、图标和颜色', 8)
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
            if (this.workDetail === 7) {
              this.focusPanel()
            } else if (this.workDetail === 8) {
              this.stylePanel()
            } else {
              if (this.workDetail === 12) { this.habitPanel() } else if (this.workDetail === 13) { this.memoPanel() } else if (this.workDetail >= 9) { this.library() } else { this.aboutPanel() }
            }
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
    if (this.workDetail === 7) { return '今日专注'; }
    if (this.workDetail === 8) { return '自定义分类'; }
    if (this.workDetail === 9) { return '我的收藏'; }
    if (this.workDetail === 10) { return '回收站'; }
    if (this.workDetail === 11) { return '任务备份'; }
    if (this.workDetail === 12) { return '习惯打卡'; }
    if (this.workDetail === 13) { return '随手记'; }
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
      if (target === 8) { this.setStyle(1); }
      this.workDetail = target;
    })
  }

  private weekDays(offset: number): number[] {
    const now = new Date();
    const start = (now.getDay() + 6) % 7;
    const dates: number[] = [];
    for (let n = 0; n < 7; n++) { dates.push(dayStart(dueAtInDays(n - start + 7 * offset))); }
    return dates;
  }

  private eventsOn(ts: number): Todo[] {
    return this.todos.filter((t: Todo) => !!t.dueAt && dayStart(t.dueAt) === ts).sort((a: Todo,b: Todo) => a.dueAt - b.dueAt);
  }

  private tickHabit(h: Habit): void {
    const day = dayStart(Date.now());
    const list = h.dates.includes(day) ? h.dates.filter((t: number) => t !== day) : h.dates.concat([day]);
    const next: Habit = { id: h.id, title: h.title, target: h.target, dates: list };
    if (this.weekHits(h) < h.target && this.weekHits(next) >= h.target) { this.celebrate('✦ 本周习惯目标达成'); }
    this.habits = this.habits.map((v: Habit) => h.id === v.id ? next : v);
    this.persist();
  }

  private addHabit(): void {
    if (!this.habitDraft.trim()) { return; }
    const h: Habit = { id: Date.now().toString(), title: this.habitDraft.trim(), dates: [], target: this.habitTarget };
    this.habits = [h].concat(this.habits);
    this.habitDraft = '';
    this.persist();
  }

  private weekHits(h: Habit): number {
    return this.weekDays(0).filter((d: number) => h.dates.includes(d)).length;
  }

  private addMemo(): void {
    if (!this.memoDraft.trim()) { return; }
    const m: Memo = { id: Date.now().toString(), text: this.memoDraft.trim(), at: Date.now() };
    this.memos = [m].concat(this.memos);
    this.memoDraft = '';
    this.persist();
  }

  private convertMemo(m: Memo): void {
    if (this.memos.some((v: Memo) => v.id === m.id && !!v.linked)) { return; }
    const task = createTodo(m.text.split('\n')[0].slice(0, 80), this.todos.reduce((max: number,t: Todo) => Math.max(max,t.orderIndex),-1)+1);
    task.note = m.text;
    this.todos = this.todos.concat([task]);
    const linked: Memo = { id: m.id, text: m.text, at: m.at, linked: task.id };
    this.memos = this.memos.map((v: Memo) => v.id === m.id ? linked : v);
    this.persist();
  }

  private spent(id: string): number {
    return this.sessions.filter((s: Session) => !id || s.task === id).reduce((sum: number, s: Session) => sum + s.minutes, 0);
  }

  @Builder
  weekPanel() {
    Column({ space: 12 }) {
      Row() {
        Button('上周').onClick(() => { this.weekOffset--; this.chosenDate = this.weekDays(this.weekOffset)[0]; })
        Blank()
        Text(this.formatFull(this.chosenDate).slice(0,10)).fontColor($r('app.color.color_text_primary'))
        Blank()
        Button('下周').onClick(() => { this.weekOffset++; this.chosenDate = this.weekDays(this.weekOffset)[0]; })
      }.width('100%')
      Row({ space: 3 }) {
        ForEach(this.weekDays(this.weekOffset), (d: number, i: number) => {
          Text('一二三四五六日'.charAt(i) + '\n' + new Date(d).getDate() + '\n' + (this.eventsOn(d).length || '·'))
            .layoutWeight(1).textAlign(TextAlign.Center).fontSize(13).height(72).borderRadius(14)
            .fontColor(d === this.chosenDate ? Color.White : $r('app.color.color_text_primary'))
            .backgroundColor(d === this.chosenDate ? '#096B59' : $r('app.color.color_card_bg')).onClick(() => { this.chosenDate = d; })
        }, (d: number) => d.toString())
      }.width('100%')
      Button('＋ 新建当天任务').onClick(() => { this.startCreate(); this.editDueAt = this.chosenDate + 9 * 3600000; })
      List({ space: 6 }) {
        ForEach(this.eventsOn(this.chosenDate), (t: Todo) => {
          ListItem() {
            Text(this.clock(t.dueAt) + (t.done ? '  ✓  ' : '  ○  ') + t.title).width('100%').padding(14)
              .fontColor($r('app.color.color_text_primary')).backgroundColor($r('app.color.color_card_bg')).borderRadius(12)
              .onClick(() => { this.openEdit(t); })
          }
        }, (t: Todo) => t.id + ':' + t.updatedAt)
      }.width('100%').layoutWeight(1)
    }.width('100%').layoutWeight(1)
  }

  @Builder
  habitPanel() {
    Scroll() {
      Column({ space: 12 }) {
        TextInput({ text: this.habitDraft, placeholder: '想坚持什么？' }).maxLength(42).onChange((v: string) => { this.habitDraft = v; })
        Row({ space: 8 }) {
          Button('−').onClick(() => { this.habitTarget = Math.max(1,this.habitTarget-1); })
          Text('每周 ' + this.habitTarget + ' 天').fontColor($r('app.color.color_text_primary'))
          Button('＋').onClick(() => { this.habitTarget = Math.min(7,this.habitTarget+1); })
          Button('添加').enabled(!!this.habitDraft.trim()).onClick(() => { this.addHabit(); })
        }
        ForEach(this.habits, (h: Habit) => {
          Column({ space: 8 }) {
            Text(h.title + ' · ' + this.weekHits(h) + '/' + h.target + (this.weekHits(h)>=h.target?'  已达标':''))
              .fontColor($r('app.color.color_text_primary')).fontSize(17)
            Row({ space: 4 }) {
              ForEach(this.weekDays(0), (d: number,i: number) => {
                Text('一二三四五六日'.charAt(i)).layoutWeight(1).height(32).textAlign(TextAlign.Center).borderRadius(12)
                  .backgroundColor(h.dates.includes(d)?'#096B59':$r('app.color.color_chip_bg'))
                  .fontColor(h.dates.includes(d)?Color.White:$r('app.color.color_text_primary'))
              })
            }.width('100%')
            Button(h.dates.includes(dayStart(Date.now()))?'✓ 今日已打卡 · 撤销':'今日打卡').onClick(() => { this.tickHabit(h); })
          }.width('100%').padding(14).borderRadius(16).backgroundColor($r('app.color.color_card_bg'))
        }, (h: Habit) => h.id + ':' + h.dates.length)
      }.width('100%')
    }.height('100%').width('100%')
  }

  @Builder
  memoPanel() {
    Scroll() {
      Column({ space: 10 }) {
        TextArea({ text: this.memoDraft, placeholder: '记下想法…' }).height(100).maxLength(1000).onChange((v: string) => { this.memoDraft = v; })
        Button('保存随手记').enabled(!!this.memoDraft.trim()).onClick(() => { this.addMemo(); })
        ForEach(this.memos, (m: Memo) => {
          Column({ space: 8 }) {
            Text('●  ' + formatTime(m.at)).fontSize(12).fontColor($r('app.color.color_primary'))
            Text(m.text).fontSize(15).fontColor($r('app.color.color_text_primary'))
            Button(m.linked?'已转为任务':'转为任务').enabled(!m.linked).onClick(() => { this.convertMemo(m); })
          }.alignItems(HorizontalAlign.Start).width('100%').padding(14).backgroundColor($r('app.color.color_card_bg')).borderRadius(14)
        }, (m: Memo) => m.id + ':' + m.linked)
      }.width('100%')
    }.height('100%').width('100%')
  }

  @Builder
  library() {
    Scroll() {
      Column({ space: 10 }) {
        if (this.workDetail === 9) {
          if (!this.todos.some((t: Todo) => t.starred)) { Text('在任务编辑页点 ☆ 收藏').fontColor($r('app.color.color_text_secondary')) }
          ForEach(this.todos.filter((t: Todo) => !!t.starred), (t: Todo) => {
            Row() {
              Text((t.done ? '✓ ' : '') + t.title).layoutWeight(1).fontColor($r('app.color.color_text_primary')).onClick(() => { this.openEdit(t); })
              Button('★ 取消收藏').fontSize(12).onClick(() => { this.setFlag(t, false); })
            }.padding(12).width('100%').backgroundColor($r('app.color.color_card_bg')).borderRadius(14)
          }, (t: Todo) => t.id + ':' + t.updatedAt)
        } else if (this.workDetail === 10) {
          Text('删除后保留 30 天 · 共 ' + this.trash.length + ' 项').fontColor($r('app.color.color_text_secondary'))
          Row({ space: 6 }) {
            Button('全选').onClick(() => { this.marked = this.trash.map((r: Removed) => r.task.id); })
            Button('恢复 ' + this.marked.length).enabled(this.marked.length > 0).onClick(() => { this.restore(this.marked); })
            Button('清空').enabled(this.trash.length > 0).backgroundColor('#B43242').onClick(() => { this.emptyTrash(); })
          }
          ForEach(this.trash, (r: Removed) => {
            Text((this.marked.includes(r.task.id) ? '✓ ' : '○ ') + r.task.title + ' · ' + formatTime(r.at))
              .fontColor($r('app.color.color_text_primary')).width('100%').padding(14).borderRadius(14).backgroundColor($r('app.color.color_card_bg'))
              .onClick(() => { this.marked = this.marked.includes(r.task.id) ? this.marked.filter((id: string) => id !== r.task.id) : this.marked.concat([r.task.id]); })
          }, (r: Removed) => r.task.id + ':' + r.at)
        } else {
          Text('备份当前任务及子任务，不含媒体文件、回收站和工作台记录。同 ID 不覆盖。').fontColor($r('app.color.color_text_secondary'))
          Button('复制任务 JSON').onClick(() => { this.exportData(); })
          Text(this.exportHint).fontColor($r('app.color.color_primary'))
          TextArea({ text: this.importText, placeholder: '在这里粘贴任务 JSON' }).height(164).onChange((v: string) => { this.importText = v; })
          Button('检查并合并').enabled(this.importText.trim().length > 0).onClick(() => { this.importTasks(); })
          Text(this.notice).fontColor($r('app.color.color_text_secondary'))
        }
      }.width('100%').padding(10)
    }.width('100%').height('100%')
  }

  @Builder
  stylePanel() {
    Scroll() {
      Column({ space: 12 }) {
        Text('选择一个分类进行自定义，已有任务会同步显示新名称。').fontSize(13).fontColor($r('app.color.color_text_secondary'))
        Flex({ wrap: FlexWrap.Wrap }) {
          ForEach(this.categoryIds().slice(1), (id: number) => {
            Button(this.catName(id)).height(38).fontSize(13).margin(3).backgroundColor(this.catColor(id))
              .border({ width: 2, color: id === this.customId ? $r('app.color.color_text_primary') : Color.Transparent })
              .onClick(() => { this.setStyle(id); })
          })
        }.width('100%')
        TextInput({ text: this.customName, placeholder: '分类名' }).maxLength(6).onChange((s: string) => { this.customName = s; })
        Row({ space: 4 }) {
          ForEach(this.icons, (icon: string) => {
            Button(icon).padding(0).layoutWeight(1).height(40).backgroundColor(this.customIcon === icon ? '#096B59' : '#597171')
              .onClick(() => { this.customIcon = icon; })
          })
        }.width('100%')
        Row({ space: 4 }) {
          ForEach(this.tones, (color: string) => {
            Button(this.customColor === color ? '✓' : '').layoutWeight(1).height(40).padding(0).backgroundColor(color)
              .onClick(() => { this.customColor = color; })
          })
        }.width('100%')
        Text(this.customIcon + ' ' + this.customName).fontColor(this.customColor).fontSize(18)
        Row({ space: 8 }) {
          Button('恢复默认').onClick(() => { this.commitStyle(true); })
          Button('保存分类').backgroundColor('#096B59').onClick(() => { this.commitStyle(false); })
        }
        Text(this.styleHint).fontColor($r('app.color.color_text_secondary'))
      }.width('100%').padding(12)
    }.width('100%').height('100%')
  }

  @Builder
  focusPanel() {
    Scroll() {
      Column({ space: 14 }) {
        Stack() {
          Progress({ value: this.minutes * 60 - this.seconds, total: this.minutes * 60, type: ProgressType.Ring })
            .width(182).height(182).color($r('app.color.color_primary'))
          Column() {
            Text(pad2(Math.floor(this.seconds / 60)) + ':' + pad2(this.seconds % 60)).fontSize(34).fontColor($r('app.color.color_text_primary'))
            Text(!this.seconds ? '本轮结束' : (this.minutes === 5 ? '休息' : '专注')).fontColor($r('app.color.color_text_secondary'))
          }
        }
        Row({ space: 6 }) {
          ForEach([25, 45, 5], (n: number) => {
            Button((n === 5 ? '休息 ' : '') + n + ' 分').layoutWeight(1).padding(0).fontSize(13).enabled(!this.running)
              .backgroundColor(this.minutes === n ? '#096B59' : '#597171').onClick(() => { this.resetTimer(n); })
          })
        }.width('100%')
        Row({ space: 8 }) {
          Button(this.running ? '暂停' : (this.seconds < this.minutes * 60 && this.seconds > 0 ? '继续' : '开始')).backgroundColor('#096B59')
            .onClick(() => { this.toggleTimer(); })
          Button('重置').onClick(() => { this.resetTimer(this.minutes); })
        }
        Text(this.running ? '本轮计时中' : '选择本轮任务 · 可选').fontSize(13).fontColor($r('app.color.color_text_secondary'))
        ForEach(this.todos.filter((t: Todo) => !t.done), (t: Todo) => {
          Text((this.focusId === t.id ? '✓  ' : '○  ') + t.title).width('100%').padding(14).borderRadius(14)
            .backgroundColor(this.focusId === t.id ? '#096B59' : $r('app.color.color_card_bg'))
            .fontColor(this.focusId === t.id ? Color.White : $r('app.color.color_text_primary'))
            .enabled(!this.running && (this.seconds === this.minutes * 60 || !this.seconds)).onClick(() => { this.focusId = this.focusId === t.id ? '' : t.id; })
        }, (t: Todo) => t.id + t.title)
      }.width('100%').padding(12)
    }.width('100%').height('100%')
  }

  private weekDates(): number[] {
    const dates: number[] = [];
    for (let i = -6; i <= 0; i++) { dates.push(dayStart(dueAtInDays(i))); }
    return dates;
  }

  private monthDates(): number[] {
    const now = new Date();
    const start = new Date(now.getFullYear(), now.getMonth(), 1);
    const dates: number[] = [];
    for (let n = 0; n < start.getDay(); n++) { dates.push(-1); }
    while (start.getMonth() === now.getMonth()) {
      dates.push(start.getTime());
      start.setDate(start.getDate() + 1);
    }
    return dates;
  }

  @Builder
  charts(week: number[], month: number[]) {
    Column({ space: 10 }) {
      Text('近 7 天完成量').fontColor($r('app.color.color_text_primary'))
      Row({ space: 4 }) {
        ForEach(week, (count: number, i: number) => {
          Column({ space: 5 }) {
            Text(count.toString()).fontSize(12).fontColor($r('app.color.color_text_primary'))
            Row().height(3 + count * 70 / week.reduce((v: number, n: number) => Math.max(v, n), 1)).width(15).borderRadius(6).backgroundColor('#24917D')
            Text(i === 6 ? '今' : new Date(this.weekDates()[i]).getDate().toString()).fontSize(12).fontColor($r('app.color.color_text_secondary'))
          }.layoutWeight(1).backgroundColor(this.chartDay === this.weekDates()[i] ? $r('app.color.color_chip_bg') : Color.Transparent)
            .borderRadius(10).onClick(() => { this.pickChartDay(this.weekDates()[i]); })
        }, (n: number, i: number) => i + ':' + n + ':' + week.join(','))
      }.width('100%').alignItems(VerticalAlign.Bottom)
      Text('本月完成热力图 · 颜色越深完成越多').fontSize(13).fontColor($r('app.color.color_text_primary'))
      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(['日','一','二','三','四','五','六'], (label: string) => {
          Text(label).width('14.28%').fontSize(12).textAlign(TextAlign.Center).fontColor($r('app.color.color_text_secondary'))
        })
        ForEach(month, (count: number, i: number) => {
          Column() {
            if (this.monthDates()[i] > 0) {
              Text(new Date(this.monthDates()[i]).getDate().toString()).width('100%').height(32).borderRadius(7)
                .fontSize(12).textAlign(TextAlign.Center).fontColor(count ? Color.White : $r('app.color.color_text_secondary'))
                .backgroundColor(count > 3 ? '#064A40' : count > 1 ? '#087869' : count ? '#318977' : $r('app.color.color_chip_bg'))
                .border({ width: this.chartDay === this.monthDates()[i] ? 2 : 0, color: '#E89F35' })
                .onClick(() => { this.pickChartDay(this.monthDates()[i]); })
            }
          }.width('14.28%').padding(2)
        }, (n: number, i: number) => i + ':' + n)
      }.width('100%')
      if (this.chartDay > 0) {
        Text(this.formatFull(this.chartDay).slice(0,10) + ' · 完成 ' + completionCounts(this.todos,[this.chartDay])[0] + ' 项')
          .fontSize(14).fontColor($r('app.color.color_primary'))
        ForEach(this.todos.filter((t: Todo) => t.done && dayStart(t.completedAt) === this.chartDay), (t: Todo) => {
          Text('✓ ' + t.title).fontSize(13).width('100%').fontColor($r('app.color.color_text_secondary'))
        })
      }
    }.padding(14).width('100%').backgroundColor($r('app.color.color_card_bg')).borderRadius(16)
  }

  @Builder
  statPanel() {
    Scroll() {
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

      Column({ space: 8 }) {
        Text('专注 ' + this.spent('') + ' 分钟 · ' + this.sessions.length + ' 轮').fontColor($r('app.color.color_text_primary'))
        ForEach(this.todos.filter((t: Todo) => !!t.budget), (t: Todo) => {
          Text(t.title + '  ' + this.spent(t.id) + '/' + t.budget + ' 分钟').fontColor($r('app.color.color_text_secondary')).fontSize(13)
          Progress({ value: Math.min(this.spent(t.id), t.budget ?? 1), total: t.budget ?? 1 }).width('100%')
        }, (t: Todo) => t.id + ':' + t.updatedAt + ':' + this.sessions.length)
        ForEach(this.sessions.slice(0, 20), (s: Session) => {
          Text(formatTime(s.at) + ' · ' + s.title + ' · ' + s.minutes + ' 分').fontSize(12).fontColor($r('app.color.color_text_secondary'))
        })
      }.padding(14).width('100%').borderRadius(16).backgroundColor($r('app.color.color_card_bg'))
      this.charts(completionCounts(this.todos, this.weekDates()), completionCounts(this.todos, this.monthDates()))
    }.width('100%')
    }.width('100%').height('100%')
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
          .border({ width: 1, color: '#6684EFD4' })
          .scale({ x: this.sliderPos >= 0 ? 1 + Math.abs(this.sliderPos - Math.round(this.sliderPos)) * 0.35 : (this.navLit ? 1.04 : 1), y: this.navLit ? 0.92 : 1 })
          .animation({ duration: 140, curve: Curve.EaseOut })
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
    .width('94%')
    .height(56)
    .backgroundBlurStyle(BlurStyle.Thick)
    .backgroundColor(this.themeMode === 1 ? '#99162726' : '#99FFFFFF')
    .borderRadius(28).margin({ bottom: 8 })
    .shadow({ radius: 14, color: '#2206322A', offsetY: 4 })
    .border({ width: 1, color: '#80FFFFFF' })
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

      if (this.themeBgKind !== 2) {
        Row().width('100%').height(180).align(Alignment.Top)
          .radialGradient({ center: [this.currentTab === 0 ? '18%' : (this.currentTab === 1 ? '50%' : '82%'), '0%'], radius: 220,
            colors: [[this.themeMode ? '#4429B8A0' : '#3375E5C8', 0], ['#0000EFA1', 1]] }).hitTestBehavior(HitTestMode.None)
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

      if (this.notice === '未保存，请先导出任务备份') {
        Text(this.notice).fontSize(14).fontColor(Color.White).backgroundColor('#B43242').padding(12).margin({ bottom: 78 })
          .onClick(() => { this.exportData(); })
      }
      if (this.cheer) {
        Text(this.cheer).padding(16).fontSize(17).fontColor('#EEFFE0').backgroundColor('#105C4F').borderRadius(24)
          .margin({ bottom: 114 }).shadow({ radius: 20, color: '#6634EFC3' }).hitTestBehavior(HitTestMode.None)
          .transition(TransitionEffect.OPACITY.combine(TransitionEffect.scale({ x: 0.7, y: 0.7 })))
      }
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
