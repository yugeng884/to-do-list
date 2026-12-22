import { common, abilityAccessCtrl } from '@kit.AbilityKit';
import { fileIo as fs, fileUri, picker } from '@kit.CoreFileKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { media } from '@kit.MediaKit';
import { allowNotices } from '../service/TaskServices';

@Component
export struct TaskExtras {
  @Link attachments: string[];
  @Link reminder: number;
  @State private hint: string = '';
  @State private recording: boolean = false;
  @State private busy: boolean = false;
  @State private playing: string = '';
  private recorder?: media.AVRecorder;
  private player?: media.AVPlayer;
  private audioFile?: fs.File;
  private audioName: string = '';
  private alarm: number = -1;
  private alive: boolean = true;

  private ctx(): common.UIAbilityContext { return this.getUIContext().getHostContext() as common.UIAbilityContext; }
  private closeFile(file: fs.File): void {
    try { fs.closeSync(file); } catch (e) { console.warn('关闭附件失败'); }
  }
  private folder(): string {
    const folder = this.ctx().filesDir + '/attachments';
    try { if (!fs.accessSync(folder)) { fs.mkdirSync(folder); } }
    catch (e) { throw new Error('无法创建附件目录'); }
    return folder;
  }
  private path(name: string): string {
    if (!/^[0-9]{10,16}_[0-9]{1,8}_[^/\\]+$/.test(name)) { throw new Error('无效附件名'); }
    return this.folder() + '/' + name;
  }
  private title(name: string): string { return name.replace(/^\d+_\d+_/, ''); }
  private name(title: string): string {
    return Date.now() + '_' + Math.floor(Math.random() * 10000000) + '_' + title.replace(/[/\\:<>|?*\u0000-\u001f]/g, '_').slice(-54);
  }
  private async pick(image: boolean): Promise<void> {
    if (this.busy || this.recording) { return; }
    this.busy = true;
    let file: fs.File | undefined;
    try {
      let uris: string[] = [];
      if (image) {
        const photos = new photoAccessHelper.PhotoViewPicker();
        const options = new photoAccessHelper.PhotoSelectOptions();
        options.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE;
        options.maxSelectNumber = 1;
        uris = (await photos.select(options)).photoUris;
      } else {
        const doc = new picker.DocumentViewPicker(this.ctx());
        uris = await doc.select();
      }
      if (!uris.length || !this.alive) { return; }
      file = await fs.open(uris[0], fs.OpenMode.READ_ONLY);
      const info = await fs.stat(file.fd);
      if (info.size > 20 * 1024 * 1024) { this.hint = '单个附件不能超过 20 MB'; return; }
      const key = this.name(file.name || (image ? '图片.jpg' : '文件'));
      await fs.copyFile(file.fd, this.path(key));
      if (this.alive) { this.attachments = this.attachments.concat([key]); this.hint = '已添加，保存任务后生效'; }
    } catch (e) { this.hint = '未选择或无法读取文件'; }
    finally { if (file) { this.closeFile(file); } this.busy = false; }
  }
  private async exportFile(key: string): Promise<void> {
    let file: fs.File | undefined;
    try {
      const path = this.path(key);
      if (!fs.accessSync(path)) { this.hint = '附件不在本机'; return; }
      const opts = new picker.DocumentSaveOptions();
      opts.newFileNames = [this.title(key)];
      const target = await new picker.DocumentViewPicker(this.ctx()).save(opts);
      if (!target.length) { return; }
      file = await fs.open(target[0], fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
      await fs.copyFile(path, file.fd);
      this.hint = '已另存';
    } catch (e) { this.hint = '未选择位置或导出失败'; }
    finally { if (file) { this.closeFile(file); } }
  }
  private stopPlay(): void {
    const active = this.player;
    this.player = undefined;
    this.playing = '';
    if (active) { active.release().catch(() => {}); }
    if (this.audioFile && !this.recorder) { this.closeFile(this.audioFile); this.audioFile = undefined; }
  }
  private async play(key: string): Promise<void> {
    if (this.recording || this.busy) { return; }
    const shouldStop = key === this.playing;
    this.stopPlay();
    if (shouldStop) { return; }
    this.busy = true;
    try {
      if (canIUse('SystemCapability.Multimedia.Media.Core') && canIUse('SystemCapability.Multimedia.Media.AVPlayer')) {
      const player = await media.createAVPlayer();
      if (!this.alive) { await player.release(); return; }
      this.player = player;
      this.playing = key;
      this.audioFile = fs.openSync(this.path(key), fs.OpenMode.READ_ONLY);
      player.on('stateChange', (v: string) => {
        if (player !== this.player) { return; }
        if (v === 'initialized') { player.prepare().catch(() => { if (this.player === player) { this.stopPlay(); } }); }
        if (v === 'prepared') { player.play().catch(() => { if (this.player === player) { this.stopPlay(); } }); }
        if (v === 'completed' || v === 'error') { this.stopPlay(); }
      });
      player.on('error', () => { if (player === this.player) { this.hint = '播放失败'; this.stopPlay(); } });
      player.url = 'fd://' + this.audioFile.fd;
      } else { this.hint = '设备不支持播放'; }
    } catch (e) { this.stopPlay(); this.hint = '附件不可用'; }
    finally { this.busy = false; }
  }
  private async record(): Promise<void> {
    if (this.busy || this.recording) { return; }
    this.stopPlay();
    this.busy = true;
    try {
      if (canIUse('SystemCapability.Multimedia.Media.Core') && canIUse('SystemCapability.Multimedia.Media.AVRecorder')) {
      const permission = await abilityAccessCtrl.createAtManager().requestPermissionsFromUser(this.ctx(), ['ohos.permission.MICROPHONE']);
      if (!this.alive || permission.authResults[0] !== 0) { this.hint = '录音需要麦克风权限'; return; }
      const rec = await media.createAVRecorder();
      if (!this.alive) { await rec.release(); return; }
      this.recorder = rec;
      this.audioName = this.name('语音.m4a');
      this.audioFile = fs.openSync(this.path(this.audioName), fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE);
      const config: media.AVRecorderConfig = {
        audioSourceType: media.AudioSourceType.AUDIO_SOURCE_TYPE_MIC,
        profile: { audioBitrate: 96000, audioChannels: 1, audioCodec: media.CodecMimeType.AUDIO_AAC,
          audioSampleRate: 48000, fileFormat: media.ContainerFormatType.CFT_MPEG_4A },
        url: 'fd://' + this.audioFile.fd
      };
      if (abilityAccessCtrl.createAtManager().checkAccessTokenSync(this.ctx().applicationInfo.accessTokenId, 'ohos.permission.MICROPHONE') !== 0) {
        this.hint = '录音需要麦克风权限'; await this.stopRecording(false); return;
      }
      await rec.prepare(config);
      if (!this.alive) { return; }
      await rec.start();
      if (!this.alive) { return; }
      this.recording = true;
      this.hint = '正在录音 · 最长 60 秒，离开前请点停止';
      this.alarm = setTimeout(() => { this.stopRecording(true); }, 60000);
      } else { this.hint = '设备不支持录音'; }
    } catch (e) { this.hint = '无法启动录音'; await this.stopRecording(false); }
    finally { this.busy = false; }
  }
  private async stopRecording(keep: boolean): Promise<void> {
    clearTimeout(this.alarm);
    const rec = this.recorder;
    if (!rec) { return; }
    this.recorder = undefined;
    const handle = this.audioFile;
    this.audioFile = undefined;
    this.busy = true;
    try {
      if (this.recording) { await rec.stop(); }
      if (keep && this.recording && this.alive) {
        this.attachments = this.attachments.concat([this.audioName]); this.hint = '语音已添加，请保存任务';
      }
    } catch (e) { this.hint = '录音未保存'; }
    finally {
      this.recording = false;
      await rec.release().catch(() => {});
      if (handle) { this.closeFile(handle); }
      this.busy = false;
    }
  }
  aboutToDisappear(): void { this.alive = false; this.stopPlay(); this.stopRecording(false); }
  private async choose(mins: number): Promise<void> {
    if (mins >= 0 && !await allowNotices(this.ctx())) { this.hint = '请在系统设置中允许通知'; return; }
    if (this.alive) { this.reminder = mins; this.hint = mins < 0 ? '已关闭' : '请设置截止时间；已过提醒时刻不会补发'; }
  }
  private preview(key: string): string {
    try { return fileUri.getUriFromPath(this.path(key)); } catch (e) { return ''; }
  }
  build() {
    Column({ space: 8 }) {
      Text('系统提醒 · 提前时间').fontSize(13).fontColor($r('app.color.color_text_secondary'))
      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach([-1, 0, 10, 30, 60], (n: number) => {
          Button(n < 0 ? '关闭' : n === 0 ? '到期' : n + ' 分').height(36).fontSize(12).margin(2)
            .backgroundColor(this.reminder === n ? '#096B59' : $r('app.color.color_chip_bg'))
            .fontColor(this.reminder === n ? Color.White : $r('app.color.color_text_primary'))
            .onClick(() => { this.choose(n); })
        })
      }.width('100%')
      Row({ space: 6 }) {
        Button('文件').fontSize(13).enabled(!this.busy && !this.recording).onClick(() => { this.pick(false); })
        Button('图片').fontSize(13).enabled(!this.busy && !this.recording).onClick(() => { this.pick(true); })
        Button(this.recording ? '停止录音' : '录音').fontSize(13).enabled(!this.busy)
          .backgroundColor(this.recording ? '#B43242' : '#096B59').onClick(() => { if (this.recording) { this.stopRecording(true); } else { this.record(); } })
      }
      ForEach(this.attachments, (key: string) => {
        Row({ space: 5 }) {
          if (/\.(png|jpe?g|heic|webp|gif)$/i.test(key)) { Image(this.preview(key)).width(40).height(40).borderRadius(8) }
          Text(this.title(key)).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
            .fontSize(13).fontColor($r('app.color.color_text_primary'))
          if (/\.(m4a|mp3|wav|aac)$/i.test(key)) {
            Button(this.playing === key ? '停止' : '播放').fontSize(12).padding(6).onClick(() => { this.play(key); })
          }
          Button('另存').fontSize(12).padding(6).onClick(() => { this.exportFile(key); })
          Button('移除').fontSize(12).padding(6).onClick(() => {
            if (this.playing === key) { this.stopPlay(); }
            this.attachments = this.attachments.filter((x: string) => x !== key);
          })
        }.width('100%')
      }, (key: string) => key)
      if (this.hint) { Text(this.hint).fontSize(12).fontColor($r('app.color.color_text_secondary')) }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
}
