import lottie, { AnimationItem } from '@ohos/lottie';
import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { PREVIEW_WELCOME_LOTTIE_SIZE } from '../common/shared/constants';

const TAG: string = 'PreviewWelcomeLottie';
const DOMAIN: number = 0x0000;
const LOTTIE_ANIMATION_NAME: string = 'preview_welcome_lottie';
const LOTTIE_RAW_FILE: string = 'window_lottie_load.json';

/** 预览欢迎态 Lottie 动画（rawfile，循环播放） */
@Component
export struct PreviewWelcomeLottie {
  private renderingSettings: RenderingContextSettings = new RenderingContextSettings(true);
  private canvasContext: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.renderingSettings);
  private animateItem: AnimationItem | null = null;
  private animationData: Record<string, Object> | null = null;
  private canvasReady: boolean = false;
  private loadRevision: number = 0;

  aboutToAppear(): void {
    this.loadAnimationData();
  }

  aboutToDisappear(): void {
    this.loadRevision++;
    this.canvasReady = false;
    this.animationData = null;
    this.destroyAnimation();
  }

  private loadAnimationData(): void {
    const revision: number = ++this.loadRevision;
    const context = getContext(this) as common.Context;
    context.resourceManager.getRawFileContent(LOTTIE_RAW_FILE).then((buffer: ArrayBuffer) => {
      if (revision !== this.loadRevision) {
        return;
      }
      const decoder = util.TextDecoder.create('utf-8', { ignoreBOM: true });
      const jsonText = decoder.decodeToString(new Uint8Array(buffer));
      this.animationData = JSON.parse(jsonText) as Record<string, Object>;
      this.tryStartAnimation();
    }).catch((error: Error) => {
      hilog.warn(DOMAIN, TAG, 'load lottie failed: %{public}s', error.message);
    });
  }

  private tryStartAnimation(): void {
    if (!this.canvasReady || this.animationData === null) {
      return;
    }
    this.startAnimation();
  }

  private startAnimation(): void {
    if (this.animationData === null) {
      return;
    }
    lottie.destroy(LOTTIE_ANIMATION_NAME);
    this.canvasContext.imageSmoothingEnabled = true;
    this.canvasContext.imageSmoothingQuality = 'medium';
    this.animateItem = lottie.loadAnimation({
      container: this.canvasContext,
      renderer: 'canvas',
      loop: true,
      autoplay: true,
      name: LOTTIE_ANIMATION_NAME,
      contentMode: 'Contain',
      animationData: this.animationData
    });
  }

  private destroyAnimation(): void {
    lottie.destroy(LOTTIE_ANIMATION_NAME);
    this.animateItem = null;
  }

  build() {
    Canvas(this.canvasContext)
      .width(PREVIEW_WELCOME_LOTTIE_SIZE)
      .height(PREVIEW_WELCOME_LOTTIE_SIZE)
      .backgroundColor(Color.Transparent)
      .onReady(() => {
        this.canvasReady = true;
        this.tryStartAnimation();
      })
  }
}
