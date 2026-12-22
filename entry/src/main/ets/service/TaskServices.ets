import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { notificationManager } from '@kit.NotificationKit';
import { reminderAgentManager } from '@kit.BackgroundTasksKit';
import { formBindingData, formProvider } from '@kit.FormKit';
import { Todo } from '../model/Todo';

interface CardData {
  summary: string;
  first: string;
  second: string;
  firstId: string;
  secondId: string;
}

interface AlarmEntry {
  signature: string;
  id: number;
}

interface AlarmSpec {
  key: string;
  title: string;
  text: string;
  at: number;
}

let screen: common.UIAbilityContext | null = null;
let queue: Promise<void> = Promise.resolve();
let focusVersion = 0;

export function clearTaskListener(): void { screen = null; }
export function completeFromCard(id: string): boolean {
  if (!screen) { return false; }
  screen.eventHub.emit('widgetToggle', id);
  return true;
}

export function cardData(items: Todo[]): formBindingData.FormBindingData {
  const end = new Date(); end.setHours(23, 59, 59, 999);
  const shown = items.filter((t: Todo) => !t.done && t.dueAt > 0 && t.dueAt <= end.getTime());
  shown.sort((a: Todo, b: Todo) => a.dueAt - b.dueAt);
  const data: CardData = { summary: '今日及逾期 · ' + shown.length, first: shown[0]?.title ?? '',
    firstId: shown[0]?.id ?? '', second: shown[1]?.title ?? '', secondId: shown[1]?.id ?? '' };
  return formBindingData.createFormBindingData(data);
}

export function systemPrefs(ctx: common.Context): preferences.Preferences {
  try { return preferences.getPreferencesSync(ctx, { name: 'task_services_v1' }); }
  catch (e) { throw new Error('无法访问系统功能设置'); }
}

export function updateCards(ctx: common.Context, items: Todo[]): void {
  try {
    const ids = systemPrefs(ctx).getSync('cards', []) as string[];
    ids.forEach((id: string) => {
      formProvider.updateForm(id, cardData(items)).catch(() => { console.warn('卡片刷新未完成'); });
    });
  } catch (e) { console.warn('无法访问桌面卡片配置'); }
}

export async function allowNotices(ctx: common.UIAbilityContext): Promise<boolean> {
  try {
    if (!await notificationManager.isNotificationEnabled()) { await notificationManager.requestEnableNotification(ctx); }
    return await notificationManager.isNotificationEnabled();
  } catch (e) { return false; }
}

async function reconcile(ctx: common.Context, wanted: AlarmSpec[], key: string): Promise<void> {
  try {
  const prefs = systemPrefs(ctx);
  const old = JSON.parse(prefs.getSync(key, '[]') as string) as AlarmEntry[];
  const next: AlarmEntry[] = [];
  for (const entry of old) {
    if (wanted.some((spec: AlarmSpec) => JSON.stringify(spec) === entry.signature)) {
      next.push(entry);
    } else {
      try { await reminderAgentManager.cancelReminder(entry.id); } catch (e) { console.warn('提醒已到期或无法取消'); }
    }
  }
  let failed: boolean = false;
  for (const spec of wanted) {
    const signature = JSON.stringify(spec);
    if (next.some((item: AlarmEntry) => item.signature === signature)) { continue; }
    const seconds = Math.ceil((spec.at - Date.now()) / 1000);
    if (seconds <= 0) { continue; }
    const request: reminderAgentManager.ReminderRequestTimer = {
      reminderType: reminderAgentManager.ReminderType.REMINDER_TYPE_TIMER,
      triggerTimeInSeconds: seconds, title: spec.title, content: spec.text,
      wantAgent: { pkgName: ctx.applicationInfo.name, abilityName: 'EntryAbility' },
      slotType: notificationManager.SlotType.SOCIAL_COMMUNICATION
    };
    try {
      const id = await reminderAgentManager.publishReminder(request);
      next.push({ signature: signature, id: id });
    } catch (e) { failed = true; }
  }
  prefs.putSync(key, JSON.stringify(next));
  await prefs.flush();
  if (failed) { throw new Error('部分系统提醒未成功排程，请检查通知权限或系统配额'); }
  } catch (e) { throw new Error('无法同步系统提醒'); }
}

function report(ctx: common.UIAbilityContext | null, message: string): void {
  try { ctx?.windowStage.getMainWindowSync().getUIContext().getPromptAction().showToast({ message: message }); }
  catch (e) { console.warn(message); }
}

export function updateTaskAlarms(ctx: common.Context, todos: Todo[]): void {
  const specs: AlarmSpec[] = [];
  todos.forEach((t: Todo) => {
    const mins = t.reminderMinutes ?? -1;
    if (t.done || ![0, 10, 30, 60].includes(mins) || !t.dueAt) { return; }
    const at = t.dueAt - mins * 60000;
    if (at > Date.now()) {
      specs.push({ key: t.id, at: at, title: mins === 0 ? '任务到期' : '还有 ' + mins + ' 分钟到期', text: t.title });
    }
  });
  specs.sort((a: AlarmSpec, b: AlarmSpec) => a.at - b.at);
  queue = queue.then(() => reconcile(ctx, specs, 'tasks')).catch(() => { report(screen, '部分任务提醒未设置，请检查系统通知权限及配额'); });
}

export function syncTaskServices(ctx: common.UIAbilityContext | null, todos: Todo[]): void {
  if (!ctx) { return; }
  screen = ctx;
  updateCards(ctx, todos);
  updateTaskAlarms(ctx, todos);
}

export function setFocusAlarm(ctx: common.UIAbilityContext | null, at: number, rest: boolean): void {
  if (!ctx) { return; }
  const version = ++focusVersion;
  queue = queue.then(async () => {
    const list: AlarmSpec[] = [];
    if (at > Date.now()) {
      if (await allowNotices(ctx)) {
        list.push({ key: 'focus', title: rest ? '休息结束' : '专注完成', text: rest ? '准备下一轮' : '休息一下吧', at: at });
      } else { report(ctx, '未开通通知，仅在应用内提示'); }
    }
    if (version === focusVersion) { await reconcile(ctx, list, 'focus'); }
  }).catch(() => { report(ctx, '专注系统通知不可用，仅在应用内提示'); });
}
