/**
 * 画布元件数据模型：引脚完全数据驱动。
 * 画布页只负责把这份模型画出来，不写死任何引脚——
 * 后面做「添加新元件」时，按实际情况生成 ComponentPin 列表
 * （数量、每边根数、名字、种类都可以变），画布渲染自动适应。
 */

/** 引脚所在边：顺时针 0 上 / 1 右 / 2 下 / 3 左 */
export class PinSide {
  static readonly TOP: number = 0;
  static readonly RIGHT: number = 1;
  static readonly BOTTOM: number = 2;
  static readonly LEFT: number = 3;
}

/** 引脚种类：决定画布配色（电源淡黄 / 特殊脚黄绿 / 普通 IO 蓝灰） */
export class PinKind {
  static readonly POWER: string = 'power';
  static readonly SPECIAL: string = 'special';
  static readonly NORMAL: string = 'normal';
}

/** 一根引脚：side + slot 决定位置（slot 从 0 开始沿边递增），kind 决定配色 */
export class ComponentPin {
  name: string;
  kind: string;
  side: number;
  slot: number;
  /** 引脚功能说明（画布上思维导图标签显示的内容，可在画布中点击编辑） */
  func: string = '';

  constructor(name: string, kind: string, side: number, slot: number) {
    this.name = name;
    this.kind = kind;
    this.side = side;
    this.slot = slot;
  }
}

/** 画布上的一个元件 */
export class CanvasComponent {
  /** 丝印名（本体中央大字） */
  name: string = '';
  /** 封装名（丝印第二行，如 LQFP48） */
  pkg: string = '';
  /** 本体边长（vp），四边引脚都贴着本体边缘 */
  bodySize: number = 280;
  /** 引脚向外延伸长度（vp） */
  pinLength: number = 34;
  pins: ComponentPin[] = [];

  constructor(name: string, pkg: string) {
    this.name = name;
    this.pkg = pkg;
  }

  /** 引脚间距 = 本体边长 / 每边最多引脚数：换元件、改引脚后自动适应 */
  pitch(): number {
    return this.bodySize / this.maxPinsPerSide();
  }

  maxPinsPerSide(): number {
    let max: number = 1;
    for (let i = 0; i < this.pins.length; i++) {
      if (this.pins[i].slot + 1 > max) {
        max = this.pins[i].slot + 1;
      }
    }
    return max;
  }

  /** 添加新元件时可用的接口：逐根追加引脚 */
  addPin(pin: ComponentPin): void {
    this.pins.push(pin);
  }

  /** 按名字找第一根引脚（返回引用，可直接改 func 等字段） */
  findPin(name: string): ComponentPin | null {
    for (let i = 0; i < this.pins.length; i++) {
      if (this.pins[i].name === name) {
        return this.pins[i];
      }
    }
    return null;
  }

  /**
   * 四边封装（QFP/QFN 类）的通用构造：按每边名字数组生成引脚，
   * 位置自动按数组顺序排布，kind 不用关心（按名字推断）。
   */
  static quad(name: string, pkg: string, bodySize: number,
              top: string[], right: string[], bottom: string[], left: string[]): CanvasComponent {
    const comp: CanvasComponent = new CanvasComponent(name, pkg);
    comp.bodySize = bodySize;
    comp.fillSide(top, PinSide.TOP);
    comp.fillSide(right, PinSide.RIGHT);
    comp.fillSide(bottom, PinSide.BOTTOM);
    comp.fillSide(left, PinSide.LEFT);
    return comp;
  }

  private fillSide(names: string[], side: number): void {
    for (let i = 0; i < names.length; i++) {
      this.pins.push(new ComponentPin(names[i], CanvasComponent.inferKind(names[i]), side, i));
    }
  }

  /** 按名字推断引脚种类；添加新元件不指定 kind 时走这里 */
  static inferKind(name: string): string {
    const upper: string = name.toUpperCase();
    if (upper.startsWith('VDD') || upper.startsWith('VSS') || upper.startsWith('VBAT') ||
      upper.startsWith('VREF')) {
      return PinKind.POWER;
    }
    if (upper === 'NRST' || upper.startsWith('BOOT')) {
      return PinKind.SPECIAL;
    }
    return PinKind.NORMAL;
  }
}

/**
 * 按元件名构造画布模型。现在只有 STM32F103 一颗；
 * 「添加新元件」落地后，这里改为按用户创建的数据生成。
 */
export function buildCanvasComponent(name: string): CanvasComponent {
  const comp: CanvasComponent = CanvasComponent.quad(
    name, 'LQFP48', 280,
    ['VDD', 'VSS', 'PB9', 'PB8', 'BOOT0', 'PB7', 'PB6', 'PB5', 'PB4', 'PB3', 'PA15', 'PA14'],
    ['VDD', 'VSS', 'PA13', 'PA12', 'PA11', 'PA10', 'PA9', 'PA8', 'PB15', 'PB14', 'PB13', 'PB12'],
    ['PA3', 'PA4', 'PA5', 'PA6', 'PA7', 'PB0', 'PB1', 'PB2', 'PB10', 'PB11', 'VSS', 'VDD'],
    ['VBAT', 'PC13', 'PC14', 'PC15', 'PD0', 'PD1', 'NRST', 'VSSA', 'VDDA', 'PA0', 'PA1', 'PA2']
  );
  // 示例功能标注（占位）：可在画布上点击标签自行输入修改
  const pa9: ComponentPin | null = comp.findPin('PA9');
  if (pa9 !== null) {
    pa9.func = 'UART1_TX';
  }
  const pa4: ComponentPin | null = comp.findPin('PA4');
  if (pa4 !== null) {
    pa4.func = 'SPI_NSS';
  }
  return comp;
}
