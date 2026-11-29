/**
 * 元件画布页：整屏一块 Canvas，用绘制 API 手绘芯片封装
 * （本体渐变、一脚圆点、丝印文字、四边引脚全部是画出来的，不是组件拼的）。
 * 元件的样子完全由 CanvasComponent 数据模型决定——引脚数量、每边根数、
 * 名字、种类都可变，后面「添加新元件」按数据传入即可，画布自动适应。
 * 画布可以按住拖动平移（拖动时清屏重画）。
 */
import { uiMaterial, window, curves } from '@kit.ArkUI';
import { BusinessError } from '@kit.BasicServicesKit';
import {
  CanvasComponent,
  ComponentPin,
  PinKind,
  PinSide,
  buildCanvasComponent
} from '../model/CanvasComponent';

/** 路由参数：元件名 */
export class ComponentCanvasParam {
  name: string = '';

  constructor(name: string) {
    this.name = name;
  }
}

// 配色（对照封装俯视图）
const PIN_COLOR_POWER: string = '#E7E3B1';
const PIN_COLOR_SPECIAL: string = '#C6CC3F';
const PIN_COLOR_NORMAL: string = '#9AA8BA';
const PIN_BORDER: string = '#FFFFFF';
const PIN_TEXT: string = '#424A57';
const BODY_COLOR_1: string = '#777C82';
const BODY_COLOR_2: string = '#666B71';
const DOT_COLOR: string = '#585D63';
const SILK_MAIN: string = '#FFFFFF';
const SILK_SUB: string = '#DDE1E6';
// 选中引脚 / 指示线的主色
const SEL_COLOR: string = '#3B5BDB';
// 缩放限制：双指捏合时夹在这个区间内
const MIN_SCALE: number = 0.3;
const MAX_SCALE: number = 4;
// 返回按钮的官方沉浸光感玻璃：交互形变 + 触摸光感。
// 页面内容区只有 Toggle 能渲染 systemMaterial，所以用 Toggle 借壳承载（同卡片关闭按钮的写法）
const BACK_GLASS: uiMaterial.ImmersiveMaterial = new uiMaterial.ImmersiveMaterial({
  style: uiMaterial.ImmersiveStyle.REGULAR,
  applyShadow: true,
  interactive: true,
  lightEffect: {}
});
// 更多菜单按钮的沉浸光感玻璃（交互光感：按压有光影）
const MENU_BTN_GLASS: uiMaterial.ImmersiveMaterial = new uiMaterial.ImmersiveMaterial({
  style: uiMaterial.ImmersiveStyle.REGULAR,
  applyShadow: true,
  interactive: true,
  lightEffect: {}
});
// 菜单面板的光感玻璃：REGULAR 档静态磨砂（interactive:false → 永不压暗）。
// 系统光斑（lightEffect）必须开 interactive 才生效，而 interactive 的形变压暗
// 无法与翻转选中态分离——「只光斑、不压暗」系统给不了，光斑改为自绘动画
// （见面板 Stack 内的 glow 层）：点按位置白色柔光放大淡出，观感同光斑
const MENU_PANEL_GLASS: uiMaterial.ImmersiveMaterial = new uiMaterial.ImmersiveMaterial({
  style: uiMaterial.ImmersiveStyle.REGULAR,
  applyShadow: true,
  interactive: false,
  lightEffect: null
});
// 一镜到底转场的弹簧曲线，三档风格任选其一：
//   灵动：curves.interpolatingSpring(0, 1.4, 200, 20)
//   适中：curves.springMotion()            ← 当前
//   优雅：curves.interpolatingSpring(0, 0.5, 167, 30)
const MENU_CURVE: ICurve = curves.springMotion();
// 按钮和菜单面板的共享元素 id（geometryTransition 配对用）
const MENU_GEO_ID: string = 'canvas-more-menu';

@Entry
@Component
struct ComponentCanvasPage {
  // 画布绘制上下文（整屏一块画布）
  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private context: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);

  @State compName: string = 'STM32F103C8T6';
  // 画布上正在渲染的元件（引脚数据驱动）
  private comp: CanvasComponent = new CanvasComponent('', '');
  // 画布平移偏移（拖动累计），不参与 UI 渲染，重画在 Canvas 里自己完成
  private offsetX: number = 0;
  private offsetY: number = 0;
  private panStartX: number = 0;
  private panStartY: number = 0;
  // 画布缩放系数（双指捏合累计），1 = 原始大小。
  // 注意不能叫 scale：会和 ArkUI 组件内置的 .scale() 属性方法冲突
  private zoom: number = 1;
  private pinchStartZoom: number = 1;
  // 当前选中的引脚（点击画布上的引脚选中，再点一下取消）
  private selPin: ComponentPin | null = null;
  @State selPinName: string = '';
  @State selFunc: string = '';
  // 指示线末端标注框的屏幕位置（vp）
  @State labelX: number = 0;
  @State labelY: number = 0;
  // 标注框锚点：贴着线端点、朝远离元件的方向生长（按引脚所在边切换）
  @State labelAnchorX: string = '50%';
  @State labelAnchorY: string = '50%';
  // 编辑卡片：'func' 改引脚功能 / 'name' 改引脚名称
  @State editorShow: boolean = false;
  @State editorMode: string = 'func';
  @State draftFunc: string = '';
  private editingPin: ComponentPin | null = null;
  // 更多菜单（「···」按钮 ⇄ 菜单面板，geometryTransition 一镜到底）
  @State menuOpen: boolean = false;
  // Toggle 的 isOn 必须锁死在 false：内部翻成选中态后玻璃材质会整体变灰
  @State btnOn: boolean = false;
  // 自绘点按光斑：触点位置 + 透明度/缩放（radialGradient 白色柔光）
  @State glowX: number = 0;
  @State glowY: number = 0;
  @State glowA: number = 0;
  @State glowS: number = 1;
  private glowSeq: number = 0;
  // 面板按压缩放：补回光感玻璃的 Q 弹手感（Down 按下缩小、Up 弹回）
  @State panelPress: boolean = false;
  // 面板形变：触点相对面板中心的归一化偏移（-1..1），
  // 按住拖动时面板朝手指方向位移+倾斜，松手弹簧归零
  @State panelDx: number = 0;
  @State panelDy: number = 0;
  // 菜单面板实际尺寸（遮罩判断点击是否落在面板内用）
  private menuW: number = 0;
  private menuH: number = 0;
  // 画布尺寸（vp），布局完成后记录
  private canvasW: number = 0;
  private canvasH: number = 0;

  aboutToAppear(): void {
    const params = this.getUIContext().getRouter().getParams() as ComponentCanvasParam;
    if (params && params.name.length > 0) {
      this.compName = params.name;
    }
    this.comp = buildCanvasComponent(this.compName);
    this.enterImmersive();
  }

  onPageHide(): void {
    this.exitImmersive();
  }

  // ==================== 沉浸式（与键盘页同一套做法）====================

  private enterImmersive(): void {
    const ctx = this.getUIContext().getHostContext();
    if (!ctx) {
      return;
    }
    window.getLastWindow(ctx).then((win: window.Window) => {
      // 先进入全屏，系统栏的显隐配置才生效
      win.setWindowLayoutFullScreen(true).then(() => {
        win.setWindowSystemBarEnable([]).catch((e: BusinessError) => {
          console.error('hide system bars failed: ' + JSON.stringify(e));
        });
      }).catch((e: BusinessError) => {
        console.error('setWindowLayoutFullScreen failed: ' + JSON.stringify(e));
      });
    }).catch((e: BusinessError) => {
      console.error('getLastWindow failed: ' + JSON.stringify(e));
    });
  }

  private exitImmersive(): void {
    const ctx = this.getUIContext().getHostContext();
    if (!ctx) {
      return;
    }
    window.getLastWindow(ctx).then((win: window.Window) => {
      win.setWindowSystemBarEnable(['status', 'navigation']).catch((e: BusinessError) => {
        console.error('restore system bars failed: ' + JSON.stringify(e));
      });
    }).catch((e: BusinessError) => {
      console.error('getLastWindow failed: ' + JSON.stringify(e));
    });
  }

  // ==================== 绘制 ====================

  private pinColor(kind: string): string {
    if (kind === PinKind.POWER) {
      return PIN_COLOR_POWER;
    }
    if (kind === PinKind.SPECIAL) {
      return PIN_COLOR_SPECIAL;
    }
    return PIN_COLOR_NORMAL;
  }

  /** 元件在画布上的矩形：side/slot → 画布坐标（以本体中心为原点） */
  private pinRect(pin: ComponentPin, half: number, pinLen: number, pitch: number): number[] {
    // [x, y, w, h]
    if (pin.side === PinSide.TOP) {
      return [-half + pin.slot * pitch, -half - pinLen, pitch, pinLen];
    }
    if (pin.side === PinSide.BOTTOM) {
      return [-half + pin.slot * pitch, half, pitch, pinLen];
    }
    if (pin.side === PinSide.LEFT) {
      return [-half - pinLen, -half + pin.slot * pitch, pinLen, pitch];
    }
    return [half, -half + pin.slot * pitch, pinLen, pitch];
  }

  /** 点击命中检测：屏幕坐标（vp）→ 芯片坐标 → 命中的引脚 */
  private hitPin(x: number, y: number): ComponentPin | null {
    const half: number = this.comp.bodySize / 2;
    const pitch: number = this.comp.pitch();
    const pinLen: number = this.comp.pinLength;
    const lx: number = (x - (this.canvasW / 2 + this.offsetX)) / this.zoom;
    const ly: number = (y - (this.canvasH / 2 + this.offsetY)) / this.zoom;
    for (let i = 0; i < this.comp.pins.length; i++) {
      const r: number[] = this.pinRect(this.comp.pins[i], half, pinLen, pitch);
      if (lx >= r[0] && lx <= r[0] + r[2] && ly >= r[1] && ly <= r[1] + r[3]) {
        return this.comp.pins[i];
      }
    }
    return null;
  }

  /**
   * 选中引脚的指示线端点：从引脚外沿中点引出，向外伸 LABEL_DIST。
   * 返回 [起点x, 起点y, 终点x, 终点y, 法线x, 法线y]（芯片坐标）
   */
  private pinLinePoints(pin: ComponentPin): number[] {
    const half: number = this.comp.bodySize / 2;
    const pitch: number = this.comp.pitch();
    const pinLen: number = this.comp.pinLength;
    const center: number = -half + (pin.slot + 0.5) * pitch;
    // 标注框引出长度：约为引脚外伸的 1.5 倍（原 3 倍缩短一半）
    const dist: number = 126;
    if (pin.side === PinSide.TOP) {
      return [center, -half - pinLen, center, -half - pinLen - dist, 0, -1];
    }
    if (pin.side === PinSide.BOTTOM) {
      return [center, half + pinLen, center, half + pinLen + dist, 0, 1];
    }
    if (pin.side === PinSide.LEFT) {
      return [-half - pinLen, center, -half - pinLen - dist, center, -1, 0];
    }
    return [half + pinLen, center, half + pinLen + dist, center, 1, 0];
  }

  // ==================== 选中与编辑 ====================

  private clearSelection(): void {
    this.selPin = null;
    this.selPinName = '';
    this.selFunc = '';
    this.editorShow = false;
    this.editingPin = null;
  }

  private onCanvasTap(x: number, y: number): void {
    const hit: ComponentPin | null = this.hitPin(x, y);
    if (hit === null) {
      // 点空白处取消选中
      this.clearSelection();
      this.drawCanvas();
      return;
    }
    if (this.selPin === hit) {
      // 再点同一个引脚 = 取消
      this.clearSelection();
      this.drawCanvas();
      return;
    }
    this.selPin = hit;
    this.selPinName = hit.name;
    this.selFunc = hit.func.length > 0 ? hit.func : '点击标注框编辑功能';
    // 锚点设为标注框朝向元件的那条边：内容变长时框只向远离元件的方向延伸
    if (hit.side === PinSide.RIGHT) {
      // 引脚在右边，线向右引出 → 标注框左边缘贴线端点，向右生长
      this.labelAnchorX = '0%';
      this.labelAnchorY = '50%';
    } else if (hit.side === PinSide.LEFT) {
      this.labelAnchorX = '100%';
      this.labelAnchorY = '50%';
    } else if (hit.side === PinSide.TOP) {
      // 线向上引出 → 标注框下边缘贴线端点，向上生长
      this.labelAnchorX = '50%';
      this.labelAnchorY = '100%';
    } else {
      this.labelAnchorX = '50%';
      this.labelAnchorY = '0%';
    }
    this.editorShow = false;
    this.editingPin = null;
    this.drawCanvas();
  }

  /** 打开编辑卡片：mode = 'name' 改引脚名 / 'func' 改引脚功能 */
  private openEditor(mode: string): void {
    if (this.selPin === null) {
      return;
    }
    this.editorMode = mode;
    this.editingPin = this.selPin;
    this.draftFunc = mode === 'name' ? this.selPin.name : this.selPin.func;
    this.editorShow = true;
  }

  private saveEditor(): void {
    if (this.editingPin !== null) {
      if (this.editorMode === 'name') {
        // 改名：空名字不生效；画布上的引脚标签也要同步重绘
        const name: string = this.draftFunc.trim();
        if (name.length > 0) {
          this.editingPin.name = name;
          this.selPinName = name;
          this.drawCanvas();
        }
      } else {
        this.editingPin.func = this.draftFunc;
        this.selFunc = this.draftFunc.length > 0 ? this.draftFunc : '点击标注框编辑功能';
      }
    }
    this.editorShow = false;
    this.editingPin = null;
  }

  // ==================== 更多菜单（··· 一镜到底） ====================

  /** 展开/收起菜单：转场逻辑必须在 animateTo 闭包内（geometryTransition 要求） */
  private toggleMenu(): void {
    this.getUIContext().animateTo({ curve: MENU_CURVE }, () => {
      this.menuOpen = !this.menuOpen;
    });
  }

  /** 菜单项点击：目前「重置视图」为真实功能，其余占位 */
  private onMenuItem(label: string): void {
    if (label === '重置视图') {
      this.zoom = 1;
      this.offsetX = 0;
      this.offsetY = 0;
      this.drawCanvas();
    }
    this.toggleMenu();
  }

  /**
   * 遮罩点击：只有点在面板矩形外才收起。
   * 玻璃 Toggle 的行间空隙不参与命中测试（会落到遮罩上），所以不能无脑关闭
   */
  private onScrimTap(x: number, y: number): void {
    if (this.menuW <= 0 || this.menuH <= 0) {
      this.toggleMenu();
      return;
    }
    const cx: number = this.canvasW / 2;
    const cy: number = this.canvasH * 0.42;
    const outside: boolean =
      x < cx - this.menuW / 2 || x > cx + this.menuW / 2 ||
      y < cy - this.menuH / 2 || y > cy + this.menuH / 2;
    if (outside) {
      this.toggleMenu();
    }
  }

  /** 触点坐标 → 面板形变偏移（clamp 到 ±1，防止拖出边界后面板飞走） */
  private syncPanelOffset(x: number, y: number): void {
    const halfW: number = this.menuW / 2;
    const halfH: number = this.menuH / 2;
    if (halfW <= 0 || halfH <= 0) {
      return;
    }
    this.panelDx = Math.max(-1, Math.min(1, (x - halfW) / halfW));
    this.panelDy = Math.max(-1, Math.min(1, (y - halfH) / halfH));
  }

  /** 触点光斑：Down 亮起并常亮、跟手移动，Up/Cancel 才淡出（seq 防连点时旧动画回火） */
  private showGlow(x: number, y: number): void {
    this.glowX = x;
    this.glowY = y;
    const seq = ++this.glowSeq;
    this.glowA = 0;
    this.glowS = 0.7;
    this.getUIContext().animateTo({ duration: 110, curve: Curve.EaseOut }, () => {
      if (seq !== this.glowSeq) {
        return;
      }
      this.glowA = 1;
      this.glowS = 1;
    });
  }

  /** 松手：光斑放大淡出 */
  private fadeGlow(): void {
    const seq = ++this.glowSeq;
    this.getUIContext().animateTo({ duration: 300, curve: Curve.EaseOut }, () => {
      if (seq !== this.glowSeq) {
        return;
      }
      this.glowA = 0;
      this.glowS = 1.3;
    });
  }

  @Builder
  menuRow(label: string) {
    Row() {
      Text(label)
        .fontSize(15)
        .fontColor('#1A2233')
        .layoutWeight(1)
      Text('›')
        .fontSize(16)
        .fontColor('#9AA4B5')
    }
    .width('100%')
    .padding({ left: 16, right: 14, top: 15, bottom: 15 })
    .borderRadius(14)
    .backgroundColor('#F2F5FA')
    .onClick(() => {
      this.onMenuItem(label);
    })
  }

  /** 全量重绘：进页面、布局变化、拖动时都走这里 */
  private drawCanvas(): void {
    if (this.canvasW <= 0 || this.canvasH <= 0 || this.comp.pins.length === 0) {
      return;
    }
    const ctx = this.context;
    const comp: CanvasComponent = this.comp;
    const pitch: number = comp.pitch();
    const half: number = comp.bodySize / 2;
    const pinLen: number = comp.pinLength;
    const cx: number = this.canvasW / 2 + this.offsetX;
    const cy: number = this.canvasH / 2 + this.offsetY;

    ctx.clearRect(0, 0, this.canvasW, this.canvasH);
    ctx.save();
    ctx.translate(cx, cy);
    // 缩放：坐标/线宽/文字随系数一起放大缩小
    ctx.scale(this.zoom, this.zoom);

    // 1. 四边引脚：矩形 + 白色分隔描边 + 引脚名
    ctx.lineWidth = 0.8;
    ctx.strokeStyle = PIN_BORDER;
    ctx.font = '8vp sans-serif';
    ctx.textAlign = 'center';
    ctx.textBaseline = 'middle';
    for (let i = 0; i < comp.pins.length; i++) {
      const pin: ComponentPin = comp.pins[i];
      const r: number[] = this.pinRect(pin, half, pinLen, pitch);
      ctx.fillStyle = this.pinColor(pin.kind);
      ctx.fillRect(r[0], r[1], r[2], r[3]);
      ctx.strokeRect(r[0], r[1], r[2], r[3]);
      ctx.fillStyle = PIN_TEXT;
      ctx.fillText(pin.name, r[0] + r[2] / 2, r[1] + r[3] / 2);
    }

    // 2. 本体：深灰渐变
    const grad: CanvasGradient = ctx.createLinearGradient(-half, -half, half, half);
    grad.addColorStop(0, BODY_COLOR_1);
    grad.addColorStop(1, BODY_COLOR_2);
    ctx.fillStyle = grad;
    ctx.fillRect(-half, -half, comp.bodySize, comp.bodySize);

    // 3. 一脚标记圆点（左上角）
    ctx.fillStyle = DOT_COLOR;
    ctx.beginPath();
    ctx.arc(-half + 18, -half + 18, 4.5, 0, Math.PI * 2);
    ctx.fill();

    // 4. 丝印：元件名 + 封装名
    ctx.textAlign = 'center';
    ctx.textBaseline = 'middle';
    ctx.fillStyle = SILK_MAIN;
    ctx.font = 'bold 20vp sans-serif';
    ctx.fillText(comp.name, 0, -12);
    ctx.fillStyle = SILK_SUB;
    ctx.font = 'italic 13vp sans-serif';
    ctx.fillText(comp.pkg, 0, 14);

    // 5. 选中引脚：高亮 + 思维导图指示线（标注框浮层由 UI 层画）
    const sel: ComponentPin | null = this.selPin;
    if (sel !== null) {
      // 高亮：整根引脚涂主色
      const r: number[] = this.pinRect(sel, half, pinLen, pitch);
      ctx.fillStyle = SEL_COLOR;
      ctx.fillRect(r[0], r[1], r[2], r[3]);
      ctx.strokeStyle = PIN_BORDER;
      ctx.lineWidth = 0.8;
      ctx.strokeRect(r[0], r[1], r[2], r[3]);
      ctx.fillStyle = '#FFFFFF';
      ctx.font = '8vp sans-serif';
      ctx.textAlign = 'center';
      ctx.textBaseline = 'middle';
      ctx.fillText(sel.name, r[0] + r[2] / 2, r[1] + r[3] / 2);

      // 指示线：三次贝塞尔的 S 形思维导图曲线 + 起点圆点
      const pts: number[] = this.pinLinePoints(sel);
      // 起点从引脚外沿沿法线再往外留出间隙，蓝点不贴着元件
      const gap: number = 16;
      const sx: number = pts[0] + pts[4] * gap;
      const sy: number = pts[1] + pts[5] * gap;
      ctx.fillStyle = SEL_COLOR;
      ctx.strokeStyle = SEL_COLOR;
      ctx.lineWidth = 2;
      ctx.lineCap = 'round';
      ctx.beginPath();
      ctx.moveTo(sx, sy);
      // 控制点：沿法线的主控 + 少量垂直偏移，形成思维导图式的柔和 S 弯
      // （控制点若和起终点共线，贝塞尔会退化成直线）
      const lineLen: number = Math.abs(pts[2] - pts[0]) + Math.abs(pts[3] - pts[1]);
      const px: number = -pts[5];
      const py: number = pts[4];
      ctx.bezierCurveTo(
        sx + pts[4] * lineLen * 0.35 + px * lineLen * 0.10,
        sy + pts[5] * lineLen * 0.35 + py * lineLen * 0.10,
        pts[2] - pts[4] * lineLen * 0.30 - px * lineLen * 0.10,
        pts[3] - pts[5] * lineLen * 0.30 - py * lineLen * 0.10,
        pts[2], pts[3]
      );
      ctx.stroke();
      ctx.beginPath();
      ctx.arc(sx, sy, 3.5, 0, Math.PI * 2);
      ctx.fill();

      // 标注框跟随：终点换算回屏幕坐标
      this.labelX = this.canvasW / 2 + this.offsetX + pts[2] * this.zoom;
      this.labelY = this.canvasH / 2 + this.offsetY + pts[3] * this.zoom;
    }

    ctx.restore();
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      // 画布：整屏，浅色 EDA 风格底
      Canvas(this.context)
        .width('100%')
        .height('100%')
        .backgroundColor('#FAFBFE')
        .onReady(() => {
          this.drawCanvas();
        })
        .onAreaChange((_oldArea: Area, newArea: Area) => {
          this.canvasW = Number(newArea.width);
          this.canvasH = Number(newArea.height);
          this.drawCanvas();
        })
        // 点击引脚选中 / 取消
        .onClick((event: ClickEvent) => {
          this.onCanvasTap(event.x, event.y);
        })
        // 画布手势挂在 Canvas 上（而不是整页）：拖按钮/面板/顶栏时不会带动画布
        .gesture(
          GestureGroup(GestureMode.Parallel,
            PanGesture({ fingers: 1, direction: PanDirection.All, distance: 5 })
              .onActionStart(() => {
                this.panStartX = this.offsetX;
                this.panStartY = this.offsetY;
              })
              .onActionUpdate((event: GestureEvent) => {
                this.offsetX = this.panStartX + event.offsetX;
                this.offsetY = this.panStartY + event.offsetY;
                this.drawCanvas();
              }),
            PinchGesture({ fingers: 2 })
              .onActionStart(() => {
                this.pinchStartZoom = this.zoom;
              })
              .onActionUpdate((event: GestureEvent) => {
                let next: number = this.pinchStartZoom * event.scale;
                if (next < MIN_SCALE) {
                  next = MIN_SCALE;
                } else if (next > MAX_SCALE) {
                  next = MAX_SCALE;
                }
                this.zoom = next;
                this.drawCanvas();
              })
          )
        )

      // 指示线末端的标注框：上行点按改引脚名，下行点按改功能（不限长度，向远离元件方向生长）
      if (this.selPinName.length > 0) {
        Column({ space: 2 }) {
          Text('引脚 ' + this.selPinName)
            .fontSize(11)
            .fontColor(SEL_COLOR)
            .onClick(() => {
              this.openEditor('name');
            })
          Text(this.selFunc)
            .fontSize(13)
            .fontWeight(FontWeight.Medium)
            .fontColor('#1A2233')
            .onClick(() => {
              this.openEditor('func');
            })
        }
        .alignItems(HorizontalAlign.Start)
        .padding({ left: 12, right: 12, top: 7, bottom: 7 })
        .borderRadius(12)
        .backgroundColor('#FFFFFF')
        .border({ width: 1.5, color: SEL_COLOR })
        .shadow({ radius: 12, color: '#263B5BDB', offsetY: 3 })
        .markAnchor({ x: this.labelAnchorX, y: this.labelAnchorY })
        .position({ x: this.labelX, y: this.labelY })
      }

      // 编辑卡片：按 editorMode 分别编辑引脚名称 / 引脚功能
      if (this.editorShow) {
        Column({ space: 12 }) {
          Text(this.editorMode === 'name' ? '编辑引脚名称' : '编辑引脚功能 · ' + this.selPinName)
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor('#1A2233')
          TextInput({ text: this.draftFunc, placeholder: this.editorMode === 'name' ? '如 PA9 / VDD' : '如 UART1_TX / SPI_NSS' })
            .fontSize(14)
            .height(42)
            .backgroundColor('#F4F6FB')
            .onChange((value: string) => {
              this.draftFunc = value;
            })
          Row({ space: 12 }) {
            Button('取消')
              .layoutWeight(1)
              .height(38)
              .backgroundColor('#EEF1F6')
              .fontColor('#4A5563')
              .onClick(() => {
                this.editorShow = false;
                this.editingPin = null;
              })
            Button('保存')
              .layoutWeight(1)
              .height(38)
              .backgroundColor(SEL_COLOR)
              .fontColor(Color.White)
              .onClick(() => {
                this.saveEditor();
              })
          }
          .width('100%')
        }
        .width(380)
        .padding(16)
        .borderRadius(16)
        .backgroundColor('#FFFFFF')
        .shadow({ radius: 20, color: '#26222A45', offsetY: 6 })
        .markAnchor({ x: '50%', y: '100%' })
        .position({ x: this.canvasW / 2, y: this.canvasH - 24 })
      }

      // 更多菜单面板：与顶栏「···」按钮同一 geometryTransition，一镜到底展开。
      // 玻璃层用 Slider 承载材质：Slider 没有 isOn、永不翻转，点按/长按只出光斑，
      // 不存在 Toggle 选中态的整块压暗（「有光效就变灰」的根源）
      if (this.menuOpen) {
        // 空白遮罩：只有点在面板矩形外才收起（面板空隙的点击不关菜单）
        Column()
          .width('100%')
          .height('100%')
          .onClick((event: ClickEvent) => {
            this.onScrimTap(event.x, event.y);
          })
        Stack() {
          // 玻璃背景层：放一套透明同构的"幽灵内容"撑尺寸（与内容层完全同高）。
          // Toggle 承载静态磨砂材质（interactive:false 永不翻转、永不压暗），
          // 命中测试关掉——点按反馈由顶层的自绘光斑负责
          Toggle({ type: ToggleType.Button, isOn: false }) {
            Column({ space: 10 }) {
              Text('更多')
                .fontSize(12)
                .width('100%')
                .padding({ left: 4 })
                .opacity(0)
              ForEach(['重置视图', '添加新元件', '引脚列表', '画布设置'], (label: string) => {
                Row() {
                  Text(label)
                    .fontSize(15)
                    .layoutWeight(1)
                  Text('›')
                    .fontSize(16)
                    .fontColor('#9AA4B5')
                }
                .width('100%')
                .padding({ left: 16, right: 14, top: 15, bottom: 15 })
                .opacity(0)
              }, (label: string) => label)
            }
            .width('100%')
            .padding(12)
          }
          .width('100%')
          .padding(0)
          .borderRadius(24)
          .backgroundColor(Color.Transparent)
          .selectedColor(Color.Transparent)
          .systemMaterial(MENU_PANEL_GLASS)
          .hitTestBehavior(HitTestMode.None)

          // 内容层：标题 + 菜单行，实际响应点击。
          // Transparent：触摸命中后继续传给父 Stack（按下光斑/缩放在那里统一处理）
          Column({ space: 10 }) {
            Text('更多')
              .fontSize(12)
              .fontColor('#8A94A6')
              .width('100%')
              .padding({ left: 4 })
            this.menuRow('重置视图')
            this.menuRow('添加新元件')
            this.menuRow('引脚列表')
            this.menuRow('画布设置')
          }
          .width('100%')
          .padding(12)
          .hitTestBehavior(HitTestMode.Transparent)

          // 自绘光斑层：点按位置白色柔光，放大淡出（只光斑、无压暗）。
          // fill 必须透明：radialGradient 画在背景层，Circle 默认灰色填充会盖住它
          if (this.glowA > 0.001) {
            Circle()
              .width(260)
              .height(260)
              .fill(Color.Transparent)
              .radialGradient({
                center: [130, 130],
                radius: 130,
                colors: [['#E6FFFFFF', 0.0], ['#00FFFFFF', 1.0]]
              })
              .position({ x: this.glowX - 130, y: this.glowY - 130 })
              .scale({ x: this.glowS, y: this.glowS })
              .opacity(this.glowA)
              .hitTestBehavior(HitTestMode.None)
          }
        }
        .scale({
          x: this.panelPress ? 0.955 : 1,
          y: this.panelPress ? 0.955 : 1
        })
        // 形变：面板朝手指方向轻微位移 + 绕触点反方向 3D 倾斜（液态玻璃被拉住的感觉）
        .translate({
          x: this.panelDx * 12,
          y: this.panelDy * 10
        })
        .rotate({
          x: -this.panelDy,
          y: this.panelDx,
          z: 0,
          angle: Math.sqrt(this.panelDx * this.panelDx + this.panelDy * this.panelDy) * 5
        })
        .animation({
          duration: 240,
          curve: curves.springMotion(0.23, 0.9)
        })
        .onTouch((event: TouchEvent) => {
          if (event.touches.length === 0) {
            return;
          }
          const tx: number = event.touches[0].x;
          const ty: number = event.touches[0].y;
          if (event.type === TouchType.Down) {
            this.panelPress = true;
            this.showGlow(tx, ty);
            this.syncPanelOffset(tx, ty);
          } else if (event.type === TouchType.Move) {
            // 光斑跟手 + 面板朝手指方向形变（经 springMotion 平滑，有液态跟随感）
            this.glowX = tx;
            this.glowY = ty;
            this.syncPanelOffset(tx, ty);
          } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
            this.panelPress = false;
            this.fadeGlow();
            this.panelDx = 0;
            this.panelDy = 0;
          }
        })
        .width(400)
        .borderRadius(24)
        .clip(true)
        .onClick(() => {
          // 吞掉面板上的点击，避免触发遮罩逻辑
        })
        .onAreaChange((_oldArea: Area, newArea: Area) => {
          this.menuW = Number(newArea.width);
          this.menuH = Number(newArea.height);
        })
        .geometryTransition(MENU_GEO_ID)
        .transition(TransitionEffect.OPACITY)
        .markAnchor({ x: '50%', y: '50%' })
        .position({ x: '50%', y: '42%' })
      }

      // 顶栏：返回 + 元件名 + 操作提示 + 更多菜单
      Row({ space: 12 }) {
        // 返回键：官方沉浸光感玻璃（Toggle 承载 systemMaterial）
        Toggle({ type: ToggleType.Button, isOn: false }) {
          Text('‹')
            .fontSize(28)
            .fontColor('#1A2233')
            .margin({ bottom: 3 })
        }
        .width(42)
        .height(42)
        .padding(0)
        .borderRadius(21)
        .backgroundColor(Color.Transparent)
        .selectedColor(Color.Transparent)
        .systemMaterial(BACK_GLASS)
        .onClick(() => {
          this.getUIContext().getRouter().back();
        })

        Column() {
          Text(this.compName)
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor('#1A2233')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text('元件画布 · 拖动平移 · 双指缩放')
            .fontSize(11)
            .fontColor('#8A94A6')
            .margin({ top: 2 })
        }
        .alignItems(HorizontalAlign.Start)

        Blank()

        // 更多菜单按钮：三个点（光感玻璃，与菜单面板共享元素转场）。
        // 菜单打开时整个按钮卸载：玻璃材质不随 opacity 淡出，必须靠「消失⇄出现」配对转场
        if (!this.menuOpen) {
          Toggle({ type: ToggleType.Button, isOn: $$this.btnOn }) {
            Row({ space: 3.5 }) {
              Circle()
                .width(3.5)
                .height(3.5)
                .fill('#1A2233')
              Circle()
                .width(3.5)
                .height(3.5)
                .fill('#1A2233')
              Circle()
                .width(3.5)
                .height(3.5)
                .fill('#1A2233')
            }
          }
          .onChange((isOn: boolean) => {
            if (isOn) {
              this.btnOn = false;
            }
          })
          .width(42)
          .height(42)
          .padding(0)
          .borderRadius(21)
          .backgroundColor(Color.Transparent)
          .selectedColor(Color.Transparent)
          .systemMaterial(MENU_BTN_GLASS)
          .geometryTransition(MENU_GEO_ID)
          .transition(TransitionEffect.OPACITY)
          .onClick(() => {
            this.toggleMenu();
          })
        }
      }
      .width('100%')
      .padding({ left: 20, right: 20, top: 14 })
    }
    .width('100%')
    .height('100%')
  }
}
