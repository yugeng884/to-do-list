import { FormExtensionAbility, formBindingData, formInfo } from '@kit.FormKit';
import { Want } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { Snapshot } from '../service/TodoRepository';
import { Todo, SortMode, normalizeTodo, withDone, nextOccurrence } from '../model/Todo';
import { cardData, completeFromCard, systemPrefs, updateCards, updateTaskAlarms } from '../service/TaskServices';
import { copyBgImage } from '../service/PhotoService';

interface Message { complete: string; }

export default class TodayAbility extends FormExtensionAbility {
  private register(id: string, add: boolean): void {
    try {
    const prefs = systemPrefs(this.context);
    const ids = (prefs.getSync('cards', []) as string[]).filter((x: string) => x !== id);
    if (add) { ids.push(id); }
    prefs.putSync('cards', ids);
    prefs.flush().catch(() => { console.warn('保存卡片列表失败'); });
    } catch (e) { console.warn('无法注册桌面卡片'); }
  }

  private db(): preferences.Preferences {
    try { return preferences.getPreferencesSync(this.context, { name: 'todo_list_store_v2' }); }
    catch (e) { throw new Error('无法读取任务库'); }
  }

  private read(): Snapshot {
    try {
    const db = this.db();
    const raw = db.getSync('workspace_v3', '') as string;
    if (raw) { return JSON.parse(raw) as Snapshot; }
    const list = JSON.parse(db.getSync('todos', '[]') as string) as Todo[];
    return { todos: list.map((t: Todo) => normalizeTodo(t)), sortMode: db.getSync('sort_mode', 0) as SortMode };
    } catch (e) { throw new Error('无法解析清单'); }
  }

  onAddForm(want: Want): formBindingData.FormBindingData {
    try {
      const id = String(want.parameters?.[formInfo.FormParam.IDENTITY_KEY] ?? '');
      if (id) { this.register(id, true); }
      return cardData(this.read().todos);
    } catch (e) { return cardData([]); }
  }

  onRemoveForm(id: string): void { this.register(id, false); }
  onUpdateForm(id: string): void {
    try { this.register(id, true); updateCards(this.context, this.read().todos); }
    catch (e) { console.warn('今日清单读取失败'); }
  }

  onFormEvent(id: string, message: string): void {
    try {
      const taskId = (JSON.parse(message) as Message).complete;
      const data = this.read();
      const item = data.todos.find((t: Todo) => t.id === taskId && !t.done);
      if (!item || completeFromCard(taskId)) { return; }
      data.todos = data.todos.map((t: Todo) => t.id === taskId ? withDone(item, true) : t);
      if (item.repeat && !data.todos.some((t: Todo) => t.previousId === taskId)) {
        const next = nextOccurrence(item, data.todos.reduce((n: number, t: Todo) => Math.max(n, t.orderIndex), -1) + 1, Date.now());
        next.bgImage = copyBgImage(item.bgImage);
        data.todos.push(next);
      }
      const db = this.db();
      db.putSync('workspace_v3', JSON.stringify(data));
      db.flush().then(() => {
        updateCards(this.context, data.todos);
        updateTaskAlarms(this.context, data.todos);
      }).catch(() => { console.warn('卡片完成操作未保存'); });
    } catch (e) { console.warn('卡片处理失败'); }
  }
}
