import { AbilityConstant, ConfigurationConstant, UIAbility, Want } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { window } from '@kit.ArkUI';
import { observeWindowInsets } from '../orca/platform/WindowInsets';

const DOMAIN: number = 0x0000;
const TAG: string = 'OrcaShell';

export default class EntryAbility extends UIAbility {
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    // 跟随系统深浅色。base/element/color.json 是浅色板，dark/ 是深色板，
    // 系统切换时由资源框架自动选择，代码里不用判分支。
    try {
      this.context.getApplicationContext().setColorMode(ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET);
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'Failed to set colorMode. Cause: %{public}s', JSON.stringify(err));
    }
    hilog.info(DOMAIN, TAG, '%{public}s', 'Ability onCreate');
  }

  onDestroy(): void {
    hilog.info(DOMAIN, TAG, '%{public}s', 'Ability onDestroy');
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    windowStage.loadContent('pages/Index', (err) => {
      if (err.code) {
        hilog.error(DOMAIN, TAG, 'Failed to load content. Cause: %{public}s', JSON.stringify(err));
        return;
      }
      hilog.info(DOMAIN, TAG, '%{public}s', 'Succeeded in loading the content.');
      // 沉浸式：窗口全屏布局，内容延伸到状态栏和导航条下方，避让由页面按安全区处理。
      try {
        // Insets before the first frame, so the page dodges the status bar without a jump.
        observeWindowInsets(windowStage.getMainWindowSync());
        windowStage.getMainWindowSync().setWindowLayoutFullScreen(true).then((): void => {
          hilog.info(DOMAIN, TAG, '%{public}s', 'Window layout set to full screen.');
        }).catch((e: Error): void => {
          hilog.error(DOMAIN, TAG, 'Failed to set full screen layout. Cause: %{public}s', JSON.stringify(e));
        });
      } catch (e) {
        hilog.error(DOMAIN, TAG, 'getMainWindowSync failed. Cause: %{public}s', JSON.stringify(e));
      }
    });
  }

  onWindowStageDestroy(): void {
    hilog.info(DOMAIN, TAG, '%{public}s', 'Ability onWindowStageDestroy');
  }

  onForeground(): void {
    hilog.info(DOMAIN, TAG, '%{public}s', 'Ability onForeground');
    // The page probes/reconnects on return: a link the OS froze while backgrounded is already
    // gone, and every call would otherwise time out one by one.
    try {
      this.context.eventHub.emit('orca.foreground');
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'foreground notify failed: %{public}s', JSON.stringify(err));
    }
  }

  onBackground(): void {
    hilog.info(DOMAIN, TAG, '%{public}s', 'Ability onBackground');
  }
}