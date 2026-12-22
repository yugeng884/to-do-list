/**
 * 待办事项数据模型（v2）
 */

/** 优先级：高 / 中 / 低 / 无 */
export enum Priority {
  None = 0,
  Low = 1,
  Medium = 2,
  High = 3
}

/** 排序模式：Auto = 按创建时间正序；Manual = 用户拖拽后的自定义顺序 */
export enum SortMode {
  Auto = 0,
  Manual = 1
}

export interface Step { title: string; done: boolean; }
export interface Removed { task: Todo; at: number; }
export interface Habit { id: string; title: string; target: number; dates: number[]; }
export interface Memo { id: string; text: string; at: number; linked?: string; }
export interface Session { task: string; at: number; minutes: number; title: string; }
export interface CategoryStyle { id: number; name: string; icon: string; color: string; }
export interface Todo {
  attachments?: string[];
  reminderMinutes?: number;
  pinned?: boolean;
  starred?: boolean;
  budget?: number;
  steps?: Step[];
  repeat?: number;
  anchorDay?: number;
  previousId?: string;
  id: string;
  title: string;
  note: string;
  done: boolean;
  priority: Priority;
  tagIds: string[];
  /** 手动排序用，越小越靠前 */
  orderIndex: number;
  createdAt: number;
  updatedAt: number;
  /** 完成时间，0 表示未完成 */
  completedAt: number;
  /** 任务卡片背景图（file:// 路径），空串表示无 */
  bgImage: string;
  /** 截止时间戳，0 表示没有截止时间 */
  dueAt: number;
  /** 任务类型：0=无 1=日常 2=学习 3=工作 4=其他 */
  category: number;
}

/** 按指定字段直接构造一条任务 */
export function makeTodo(title: string, orderIndex: number, priority: Priority, createdAt: number): Todo {
  return {
    id: `${createdAt}-${Math.floor(Math.random() * 100000)}`,
    title: title,
    note: '',
    done: false,
    priority: priority,
    tagIds: [],
    orderIndex: orderIndex,
    createdAt: createdAt,
    updatedAt: createdAt,
    completedAt: 0,
    bgImage: '',
    dueAt: 0,
    category: 0
  };
}

/** 创建一条新任务 */
export function createTodo(title: string, orderIndex: number): Todo {
  return makeTodo(title, orderIndex, Priority.None, Date.now());
}

/** 兼容旧版本数据：补齐新增字段 */
export function normalizeTodo(raw: Todo): Todo {
  return {
    id: raw.id,
    attachments: raw.attachments, reminderMinutes: raw.reminderMinutes,
    pinned: raw.pinned, starred: raw.starred, budget: raw.budget,
    steps: raw.steps ?? [], repeat: raw.repeat ?? 0, anchorDay: raw.anchorDay, previousId: raw.previousId,
    title: raw.title ? raw.title : '',
    note: raw.note ? raw.note : '',
    done: raw.done ? raw.done : false,
    priority: raw.priority ? raw.priority : Priority.None,
    tagIds: raw.tagIds ? raw.tagIds : [],
    orderIndex: raw.orderIndex ? raw.orderIndex : 0,
    createdAt: raw.createdAt ? raw.createdAt : 0,
    updatedAt: raw.updatedAt ? raw.updatedAt : (raw.createdAt ? raw.createdAt : 0),
    completedAt: raw.completedAt ? raw.completedAt : 0,
    bgImage: raw.bgImage ? raw.bgImage : '',
    dueAt: raw.dueAt ? raw.dueAt : 0,
    category: raw.category ? raw.category : 0
  };
}

/** 改变完成状态后的新对象 */
export function withDone(item: Todo, done: boolean): Todo {
  return {
    id: item.id,
    attachments: item.attachments, reminderMinutes: item.reminderMinutes,
    pinned: item.pinned, starred: item.starred, budget: item.budget,
    steps: item.steps, repeat: item.repeat, anchorDay: item.anchorDay, previousId: item.previousId,
    title: item.title,
    note: item.note,
    done: done,
    priority: item.priority,
    tagIds: item.tagIds,
    orderIndex: item.orderIndex,
    createdAt: item.createdAt,
    updatedAt: Date.now(),
    completedAt: done ? Date.now() : 0,
    bgImage: item.bgImage,
    dueAt: item.dueAt,
    category: item.category
  };
}

/** 改变排序序号后的新对象 */
export function withOrder(item: Todo, orderIndex: number): Todo {
  return {
    id: item.id,
    attachments: item.attachments, reminderMinutes: item.reminderMinutes,
    pinned: item.pinned, starred: item.starred, budget: item.budget,
    steps: item.steps, repeat: item.repeat, anchorDay: item.anchorDay, previousId: item.previousId,
    title: item.title,
    note: item.note,
    done: item.done,
    priority: item.priority,
    tagIds: item.tagIds,
    orderIndex: orderIndex,
    createdAt: item.createdAt,
    updatedAt: Date.now(),
    completedAt: item.completedAt,
    bgImage: item.bgImage,
    dueAt: item.dueAt,
    category: item.category
  };
}

/** 编辑标题 / 优先级 / 背景 / 截止时间后的新对象 */
export function withEdited(item: Todo, title: string, priority: Priority, bgImage: string, dueAt: number, category: number): Todo {
  return {
    id: item.id,
    attachments: item.attachments, reminderMinutes: item.reminderMinutes,
    pinned: item.pinned, starred: item.starred, budget: item.budget,
    steps: item.steps, repeat: item.repeat, anchorDay: item.anchorDay, previousId: item.previousId,
    title: title,
    note: item.note,
    done: item.done,
    priority: priority,
    tagIds: item.tagIds,
    orderIndex: item.orderIndex,
    createdAt: item.createdAt,
    updatedAt: Date.now(),
    completedAt: item.completedAt,
    bgImage: bgImage,
    dueAt: dueAt,
    category: category
  };
}

// Each completion advances one calendar period. Preserve the intended month day across short months.
export function nextOccurrence(item: Todo, order: number, now: number): Todo {
  const date: Date = new Date(item.dueAt || now);
  const anchor: number = item.anchorDay || date.getDate();
  if (item.repeat === 3) {
    date.setDate(1);
    date.setMonth(date.getMonth() + 1);
    date.setDate(Math.min(anchor, new Date(date.getFullYear(), date.getMonth() + 1, 0).getDate()));
  } else {
    date.setDate(date.getDate() + (item.repeat === 2 ? 7 : 1));
  }
  if (!item.dueAt) { date.setHours(23, 59, 59, 0); }
  const next: Todo = makeTodo(item.title, order, item.priority, now);
  next.category = item.category;
  next.attachments = item.attachments?.slice();
  next.reminderMinutes = item.reminderMinutes;
  next.pinned = item.pinned;
  next.starred = item.starred;
  next.budget = item.budget;
  next.note = item.note;
  next.tagIds = item.tagIds.slice();
  next.dueAt = date.getTime();
  next.anchorDay = anchor;
  next.repeat = item.repeat;
  next.previousId = item.id;
  next.steps = (item.steps ?? []).map((s: Step): Step => { return { title: s.title, done: false }; });
  return next;
}

export function completionCounts(items: Todo[], dates: number[]): number[] {
  const counts: number[] = dates.map(() => 0);
  items.forEach((t: Todo) => {
    if (!t.done || t.completedAt <= 0) { return; }
    const index: number = dates.indexOf(dayStartOf(t.completedAt));
    if (index >= 0) { counts[index]++; }
  });
  return counts;
}

// ---------------- 截止时间相关 ----------------

/** 某天零点的时间戳 */
function dayStartOf(ts: number): number {
  const d: Date = new Date(ts);
  d.setHours(0, 0, 0, 0);
  return d.getTime();
}

/**
 * 距离截止还有几个"自然日"：0 = 今天，1 = 明天，-1 = 逾期 1 天。
 * 没有截止时间返回一个很大的数。
 */
export function daysLeft(dueAt: number): number {
  if (dueAt <= 0) {
    return 99999;
  }
  const today: number = dayStartOf(Date.now());
  const due: number = dayStartOf(dueAt);
  return Math.round((due - today) / 86400000);
}

/** 截止时间文案 */
export function dueText(item: Todo): string {
  if (item.dueAt <= 0) {
    return '';
  }
  const n: number = daysLeft(item.dueAt);
  if (n < 0) {
    return `逾期 ${-n} 天`;
  }
  if (n === 0) {
    return '今天到期';
  }
  if (n === 1) {
    return '明天到期';
  }
  return `还剩 ${n} 天`;
}

/** 由截止时间推导出的紧急度（会随时间自动升级） */
export function urgencyOf(item: Todo): Priority {
  if (item.dueAt <= 0) {
    return Priority.None;
  }
  const n: number = daysLeft(item.dueAt);
  if (n <= 1) {
    return Priority.High;
  }
  if (n <= 3) {
    return Priority.Medium;
  }
  return Priority.Low;
}

/**
 * 实际生效的优先级：
 * 只要用户手动设过（非"无"），就以手动为准——手动优先级高于截止时间的自动升级；
 * 未手动设置时，才用截止时间推导出的等级。
 */
export function effectivePriority(item: Todo): Priority {
  if (item.priority !== Priority.None) {
    return item.priority;
  }
  return urgencyOf(item);
}

/** 取「今天 + n 天」当天 23:59:59 的时间戳 */
export function dueAtInDays(n: number): number {
  const d: Date = new Date();
  d.setDate(d.getDate() + n);
  d.setHours(23, 59, 59, 0);
  return d.getTime();
}
