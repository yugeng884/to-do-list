const storage: LocalStorage = new LocalStorage();
@Entry(storage)
@Component
struct TodayCard {
  @LocalStorageProp('summary') summary: string = '今日待办';
  @LocalStorageProp('first') first: string = '';
  @LocalStorageProp('second') second: string = '';
  @LocalStorageProp('firstId') firstId: string = '';
  @LocalStorageProp('secondId') secondId: string = '';

  private openApp(): void {
    postCardAction(this, { action: 'router', abilityName: 'EntryAbility', params: {} });
  }

  @Builder
  taskLine(title: string, id: string) {
    Row({ space: 6 }) {
      Text('○').fontSize(24).fontColor('#ACF4DC').width(38).height(38).textAlign(TextAlign.Center)
        .onClick(() => { postCardAction(this, { action: 'message', params: { complete: id } }); })
      Text(title).fontSize(14).fontColor('#FFFFFF').maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1).onClick(() => { this.openApp(); })
    }.width('100%')
  }

  build() {
    Column({ space: 3 }) {
      Text(this.summary + '    ›').fontSize(15).fontWeight(FontWeight.Bold).fontColor('#BBF8E2')
        .width('100%').height(32).onClick(() => { this.openApp(); })
      if (this.firstId.length > 0) {
        this.taskLine(this.first, this.firstId)
        if (this.secondId.length > 0) { this.taskLine(this.second, this.secondId) }
      } else {
        Text('暂无到期任务 · 打开清单').fontSize(15).fontColor('#FFFFFF').onClick(() => { this.openApp(); })
      }
    }.padding(14).width('100%').height('100%').justifyContent(FlexAlign.Center)
      .linearGradient({ angle: 115, colors: [['#103D3B', 0], ['#127564', 1]] })
  }
}
