import { AbilityConstant, Configuration, ConfigurationConstant, UIAbility, Want } from '@kit.AbilityKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { LexiTheme } from '../core/LexiTheme';
import { window } from '@kit.ArkUI';
import { LexiOfflineSpeech } from '../core/LexiOfflineSpeech';
import { LexiNoteSpeech } from '../core/LexiNoteSpeech';
import { LexiShareService } from '../core/LexiShareService';
import { LexiStorageService } from '../core/LexiStorageService';
import { LexiI18n } from '../core/LexiI18n';
import { LexiAppearanceSettings } from '../core/LexiAppearanceSettings';
import { LexiEditorSettings } from '../core/LexiEditorSettings';
import { LexiInterfaceSettings } from '../core/LexiInterfaceSettings';
import { LexiHotkeySettings } from '../core/LexiHotkeySettings';

const DOMAIN: number = 0x1051;
const PC_TITLE_BUTTON_SIZE: number = 32;
const PC_TITLE_BUTTON_GAP: number = 8;
const PC_TITLE_BUTTON_RIGHT: number = 8;

// A separate ability gives each requested document its own native desktop window.
export default class DocumentAbility extends UIAbility {
  private documentId: string = '';
  private mainWindow: window.Window | undefined;
  private windowKey: string = `DocumentAbility:${Date.now()}:${Math.floor(Math.random() * 10000)}`;
  private titleIntegrated: boolean = false;
  private windowEventListening: boolean = false;
  private originalDecorVisible: boolean = true;
  private originalDecorHeight: number = 37;
  private originalButtonStyle: window.DecorButtonStyle | undefined;
  private readonly windowEventListener: (event: window.WindowEventType) => void =
    (event: window.WindowEventType): void => { this.handleWindowEvent(event); };
  onBackground(): void {
    AppStorage.setOrCreate<boolean>('lexiAbilityForeground', false);
    LexiOfflineSpeech.interruptAll();
    LexiNoteSpeech.onWindowBackground(this.windowKey);
    LexiShareService.unregisterWindow(this.windowKey);
    LexiStorageService.flushRegisteredDrafts().catch((): void => {});
  }
  onForeground(): void {
    AppStorage.setOrCreate<boolean>('lexiAbilityForeground', true);
    LexiNoteSpeech.onWindowForeground(this.windowKey);
    LexiShareService.registerWindow(this.windowKey, this.context, this.mainWindow);
    AppStorage.setOrCreate<number>('lexiWorkspaceRevision', (AppStorage.get<number>('lexiWorkspaceRevision') || 0) + 1);
  }

  private registerWindowEvent(): void {
    if (!this.mainWindow) { return; }
    try {
      this.mainWindow.on('windowEvent', this.windowEventListener);
      this.windowEventListening = true;
    } catch { this.windowEventListening = false; }
  }

  private handleWindowEvent(event: window.WindowEventType): void {
    if (event === window.WindowEventType.WINDOW_ACTIVE) {
      LexiShareService.registerWindow(this.windowKey, this.context, this.mainWindow);
      return;
    }
    if (event === window.WindowEventType.WINDOW_INACTIVE) {
      LexiStorageService.flushRegisteredDrafts().catch((): void => {});
    }
  }
  onCreate(want: Want, _launchParam: AbilityConstant.LaunchParam): void {
    this.onConfigurationUpdate(this.context.config);
    this.documentId = (want.parameters?.noteId as string) || '';
  }
  onConfigurationUpdate(configuration: Configuration): void {
    AppStorage.setOrCreate('lexiColorMode', configuration.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK ? 1 : 0);
    LexiTheme.refresh();
    this.updatePcButtonStyle(configuration);
  }

  private configurePcTitleBar(): void {
    if (!this.mainWindow || deviceInfo.deviceType !== '2in1' || this.titleIntegrated) { return; }
    try {
      this.originalDecorVisible = this.mainWindow.getWindowDecorVisible();
      this.originalDecorHeight = this.mainWindow.getWindowDecorHeight();
      this.originalButtonStyle = this.mainWindow.getDecorButtonStyle();
      this.titleIntegrated = true;
      this.mainWindow.setWindowDecorHeight(52);
      this.mainWindow.setWindowDecorVisible(false);
      this.updatePcButtonStyle(this.context.config);
    } catch {
      this.restorePcTitleBar();
      hilog.warn(DOMAIN, 'LexiNote', 'Integrated PC title bar unavailable in DocumentAbility; keeping system decoration');
    }
  }

  private updatePcButtonStyle(configuration: Configuration): void {
    if (!this.mainWindow || !this.titleIntegrated) { return; }
    try {
      this.mainWindow.setDecorButtonStyle({
        colorMode: configuration.colorMode,
        buttonBackgroundSize: PC_TITLE_BUTTON_SIZE,
        buttonIconSize: 18,
        buttonBackgroundCornerRadius: 6,
        spacingBetweenButtons: PC_TITLE_BUTTON_GAP,
        closeButtonRightMargin: PC_TITLE_BUTTON_RIGHT
      });
    } catch {
      hilog.warn(DOMAIN, 'LexiNote', 'Using default window button appearance in DocumentAbility');
    }
  }

  private restorePcTitleBar(): void {
    if (!this.mainWindow || !this.titleIntegrated) { return; }
    this.titleIntegrated = false;
    try { this.mainWindow.setWindowDecorHeight(this.originalDecorHeight); } catch {}
    try {
      if (this.originalButtonStyle) { this.mainWindow.setDecorButtonStyle(this.originalButtonStyle); }
    } catch {}
    try { this.mainWindow.setWindowDecorVisible(this.originalDecorVisible); } catch {}
  }
  onWindowStageCreate(stage: window.WindowStage): void {
    this.loadWindow(stage).catch((): void => { this.context.terminateSelf(); });
  }
  private async loadWindow(stage: window.WindowStage): Promise<void> {
    await LexiStorageService.init(this.context);
    const doc = this.documentId.startsWith('map:') ?
      await LexiStorageService.getMindMapById(this.documentId.substring(4)) : await LexiStorageService.getNoteById(this.documentId);
    if (!doc) { throw new Error('文档已不存在'); }
    LexiStorageService.bindWindowWorkspace(doc.vaultId);
    await LexiI18n.load();
    await LexiAppearanceSettings.load();
    await LexiEditorSettings.load();
    await LexiHotkeySettings.load();
    await LexiInterfaceSettings.load();
    const theme = await LexiStorageService.getSetting('theme', 'system');
    this.context.getApplicationContext().setColorMode(theme === 'dark' ? ConfigurationConstant.ColorMode.COLOR_MODE_DARK :
      theme === 'light' ? ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT : ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET);
    const storage = new LocalStorage();
    storage.setOrCreate<string>('documentNoteId', this.documentId);
    stage.loadContent('pages/DocumentWindow', storage).then((): void => {
      const main = stage.getMainWindowSync();
      this.mainWindow = main;
      LexiTheme.bindWindow(main);
      LexiInterfaceSettings.attachStage(stage);
      this.configurePcTitleBar();
      LexiShareService.registerWindow(this.windowKey, this.context, this.mainWindow);
      this.registerWindowEvent();
    }).catch((): void => { this.context.terminateSelf(); });
  }
  onWindowStageDestroy(): void {
    LexiStorageService.flushRegisteredDrafts().catch((): void => {});
    LexiNoteSpeech.onWindowBackground(this.windowKey);
    if (this.mainWindow && this.windowEventListening) {
      try { this.mainWindow.off('windowEvent', this.windowEventListener); } catch {}
    }
    this.windowEventListening = false;
    LexiTheme.bindWindow(undefined);
    LexiInterfaceSettings.detachStage();
    LexiShareService.unregisterWindow(this.windowKey);
    this.restorePcTitleBar();
    this.mainWindow = undefined;
  }
}
