import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { CategoryStyle, Removed, Habit, Memo, Session, Todo, SortMode, normalizeTodo } from '../model/Todo';

const STORE_NAME: string = 'todo_list_store_v2';
const KEY_TODOS: string = 'todos';
const KEY_SORT_MODE: string = 'sort_mode';
const KEY_THEME: string = 'theme_mode';
const KEY_SEARCH_HISTORY: string = 'search_history';
const KEY_BG_KIND: string = 'theme_bg_kind';
const KEY_BG_VALUE: string = 'theme_bg_value';
const TAG: string = '[TodoList][Repo]';

/** 一次性读出的数据快照 */
export interface Snapshot {
  todos: Todo[];
  trash?: Removed[];
  habits?: Habit[];
  memos?: Memo[];
  sessions?: Session[];
  sortMode: SortMode;
}

/**
 * 数据仓储层：页面只和它打交道，不直接碰 Preferences。
 * 以后换关系型数据库，只改这个文件。
 */
export class TodoRepository {
  private writes: Promise<void> = Promise.resolve();
  private blocked: boolean = false;
  private prefs: preferences.Preferences | null = null;

  async init(context: common.UIAbilityContext): Promise<void> {
    try {
      const options: preferences.Options = { name: STORE_NAME };
      this.prefs = await preferences.getPreferences(context, options);
    } catch (e) {
      console.error(`${TAG} 初始化存储失败: ${JSON.stringify(e)}`);
      this.prefs = null;
    }
  }

  async load(): Promise<Snapshot> {
    const empty: Snapshot = { todos: [], sortMode: SortMode.Auto };
    if (this.prefs === null) {
      return empty;
    }
    try {
      const stored = await this.prefs.get('workspace_v3', '') as string;
      if (stored) {
        const data = JSON.parse(stored) as Snapshot;
        data.todos = data.todos.map((t: Todo) => normalizeTodo(t));
        return data;
      }
      const rawTodos: string = await this.prefs.get(KEY_TODOS, '[]') as string;
      const rawMode: number = await this.prefs.get(KEY_SORT_MODE, 0) as number;
      const parsed: Todo[] = JSON.parse(rawTodos) as Todo[];
      const list: Todo[] = parsed.map((item: Todo) => normalizeTodo(item));
      return {
        todos: list,
        sortMode: rawMode === 1 ? SortMode.Manual : SortMode.Auto
      };
    } catch (e) {
      this.blocked = true;
      console.error(`${TAG} 读取数据失败: ${JSON.stringify(e)}`);
      return empty;
    }
  }

  async loadTheme(): Promise<number> {
    if (this.prefs === null) {
      return 0;
    }
    try {
      const v: number = await this.prefs.get(KEY_THEME, 0) as number;
      return v === 1 ? 1 : 0;
    } catch (e) {
      return 0;
    }
  }

  async saveTheme(mode: number): Promise<void> {
    if (this.prefs === null) {
      return;
    }
    try {
      await this.prefs.put(KEY_THEME, mode);
      await this.prefs.flush();
    } catch (e) {
      console.error(`${TAG} 保存主题失败: ${JSON.stringify(e)}`);
    }
  }


  async loadSearchHistory(): Promise<string[]> {
    if (this.prefs === null) {
      return [];
    }
    try {
      const raw: string = await this.prefs.get(KEY_SEARCH_HISTORY, '[]') as string;
      const arr: string[] = JSON.parse(raw) as string[];
      return arr;
    } catch (e) {
      return [];
    }
  }

  async saveSearchHistory(list: string[]): Promise<void> {
    if (this.prefs === null) {
      return;
    }
    try {
      await this.prefs.put(KEY_SEARCH_HISTORY, JSON.stringify(list));
      await this.prefs.flush();
    } catch (e) {
      console.error(`${TAG} 保存搜索历史失败: ${JSON.stringify(e)}`);
    }
  }

  async loadBgKind(): Promise<number> {
    if (this.prefs === null) {
      return 0;
    }
    try {
      return await this.prefs.get(KEY_BG_KIND, 0) as number;
    } catch (e) {
      return 0;
    }
  }

  async loadBgValue(): Promise<string> {
    if (this.prefs === null) {
      return '';
    }
    try {
      return await this.prefs.get(KEY_BG_VALUE, '') as string;
    } catch (e) {
      return '';
    }
  }

  async saveBg(kind: number, value: string): Promise<void> {
    if (this.prefs === null) {
      return;
    }
    try {
      await this.prefs.put(KEY_BG_KIND, kind);
      await this.prefs.put(KEY_BG_VALUE, value);
      await this.prefs.flush();
    } catch (e) {
      console.error(`${TAG} 保存背景失败: ${JSON.stringify(e)}`);
    }
  }
  async loadStyles(): Promise<CategoryStyle[]> {
    if (!this.prefs) { return []; }
    try {
      return JSON.parse(await this.prefs.get('category_styles', '[]') as string) as CategoryStyle[];
    } catch (e) { return []; }
  }

  async saveStyles(styles: CategoryStyle[]): Promise<void> {
    if (!this.prefs) { throw new Error('No storage'); }
    try {
      await this.prefs.put('category_styles', JSON.stringify(styles));
      await this.prefs.flush();
    } catch (e) { throw new Error('Failed to store category styles'); }
  }

  async save(snapshot: Snapshot): Promise<void> {
    const db = this.prefs;
    if (!db || this.blocked) { throw new Error('数据未就绪，请导出后重试'); }
    const raw = JSON.stringify(snapshot);
    const job = this.writes.then(async () => {
      try {
        await db.put('workspace_v3', raw);
        await db.flush();
      } catch (e) { throw new Error('保存失败，请导出备份'); }
    });
    this.writes = job.catch(() => {});
    return job;
  }
}
