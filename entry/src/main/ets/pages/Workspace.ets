import { hilog } from '@kit.PerformanceAnalysisKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { common } from '@kit.AbilityKit';
import { ChatPanel } from '../components/ChatPanel';
import { FileTreePanel } from '../components/FileTree';
import { HorizontalResizeHandle } from '../components/HorizontalResizeHandle';
import { IconButton } from '../components/IconButton';
import { NameInputDialog } from '../components/NameInputDialog';
import { PreviewPanel } from '../components/PreviewPanel';
import { PreviewToolbar } from '../components/PreviewToolbar';
import { RequirementsPanel } from '../components/RequirementsPanel';
import { SettingsIconButton } from '../components/SettingsIconButton';
import { AppState } from '../viewmodel/AppState';
import { ChatViewModel } from '../viewmodel/ChatViewModel';
import { FileTreeViewModel } from '../viewmodel/FileTreeViewModel';
import { PreviewViewModel } from '../viewmodel/PreviewViewModel';
import { ProjectViewModel } from '../viewmodel/ProjectViewModel';
import { RequirementViewModel, RequirementUiState } from '../viewmodel/RequirementViewModel';
import { LaunchIntentService } from '../service/LaunchIntentService';
import { WorkspaceExitGuardService } from '../service/WorkspaceExitGuardService';
import { WorkspaceNavigationService } from '../service/WorkspaceNavigationService';
import { PreviewElementPayload, PreviewContextSnapshot } from '../model/RequirementTypes';
import { APP_NAV_BAR_HEIGHT } from '../components/AppNavBar';
import {
  WORKSPACE_OUTER_PADDING,
  WORKSPACE_PANEL_GAP,
  WORKSPACE_PANEL_RADIUS,
  WORKSPACE_PREVIEW_INSET,
  WORKSPACE_RESIZE_HIT_WIDTH
} from '../common/shared/constants';
import { TitleButtonReserve } from '../components/TitleButtonReserve';
import { WindowChromeService } from '../service/WindowChromeService';
import { FileTreeUiState } from '../model/FileTreeTypes';
import { ChatMessage } from '../model/ChatTypes';
import { PreviewUiState } from '../model/PreviewTypes';

type WorkspaceTab = 'create' | 'requirements' | 'preview';

const TAG: string = 'Workspace';
const DOMAIN: number = 0x0000;

/** 创建 Tab 三栏默认/约束宽度（vp） */
const CREATE_FILE_TREE_DEFAULT: number = 240;
const CREATE_FILE_TREE_MIN: number = 160;
const CREATE_FILE_TREE_MAX: number = 420;
const CREATE_CHAT_DEFAULT: number = 300;
const CREATE_CHAT_MIN: number = 240;
const CREATE_CHAT_MAX: number = 520;
const CREATE_PREVIEW_MIN: number = 200;
const REQUIREMENTS_PANEL_DEFAULT: number = 320;
const REQUIREMENTS_PANEL_MIN: number = 260;
const REQUIREMENTS_PANEL_MAX: number = 520;
const SIDEBAR_ANIMATION: AnimateParam = { duration: 260, curve: Curve.EaseInOut };
const PANEL_LAYOUT_INSTANT: AnimateParam = { duration: 0, curve: Curve.Linear };

@Entry
@Component
struct Workspace {
  @State projectName: string = '';
  @State exportMode: string = 'edit';
  @State fileTreeState: FileTreeUiState = FileTreeViewModel.getInstance().uiState;
  @State fileTreeRefreshKey: number = 0;
  @State chatMessages: ChatMessage[] = [];
  @State chatIsStreaming: boolean = false;
  @State chatRefreshKey: number = 0;
  @State chatStreamTailLength: number = 0;
  @State chatStepRevision: number = 0;
  @State chatShowWritePermission: boolean = false;
  private lastSyncedStreaming: boolean = false;
  @State chatPendingWriteCount: number = 0;
  @State previewState: PreviewUiState = new PreviewUiState();
  @State isPreviewMode: boolean = false;
  @State activeTab: WorkspaceTab = 'create';
  @State isSaving: boolean = false;
  @State isExporting: boolean = false;
  @State createFileTreeWidth: number = CREATE_FILE_TREE_DEFAULT;
  @State createChatWidth: number = CREATE_CHAT_DEFAULT;
  @State chatPanelVisible: boolean = true;
  @State panelLayoutAnimated: boolean = false;
  @State requirementsPanelWidth: number = REQUIREMENTS_PANEL_DEFAULT;
  @State requirementState: RequirementUiState = RequirementViewModel.getInstance().uiState;
  @State requirementRefreshKey: number = 0;
  @State previewRefreshKey: number = 0;

  private fileTreeVm: FileTreeViewModel = FileTreeViewModel.getInstance();
  private chatVm: ChatViewModel = ChatViewModel.getInstance();
  private previewVm: PreviewViewModel = PreviewViewModel.getInstance();
  private requirementVm: RequirementViewModel = RequirementViewModel.getInstance();
  private projectVm: ProjectViewModel = ProjectViewModel.getInstance();
  private nameDialogController: CustomDialogController | null = null;
  private syncedPagePath: string = '';
  private fileTreeDragStartWidth: number = CREATE_FILE_TREE_DEFAULT;
  private chatDragStartWidth: number = CREATE_CHAT_DEFAULT;
  private requirementsDragStartWidth: number = REQUIREMENTS_PANEL_DEFAULT;
  private previewUiListener: (() => void) | null = null;
  private previewSyncScheduled: boolean = false;

  aboutToAppear(): void {
    WindowChromeService.maximizeMainWindow().then(() => {
      this.schedulePanelLayoutAnimation();
    }).catch(() => {
      this.schedulePanelLayoutAnimation();
    });

    const state = AppState.getInstance();
    const project = state.currentProject;
    if (project === null) {
      hilog.warn(DOMAIN, TAG, 'no project open, redirect to Index');
      this.getUIContext().getRouter().replaceUrl({ url: 'pages/Index' }).catch((error: BusinessError) => {
        hilog.error(DOMAIN, TAG, 'replaceUrl failed: %{public}d', error.code);
      });
      return;
    }

    this.projectName = project.name;
    this.exportMode = project.exportMode;
    this.isPreviewMode = project.exportMode === 'preview';
    WorkspaceExitGuardService.registerConfirmHandler(() => {
      return this.confirmWorkspaceExit();
    });

    if (WorkspaceNavigationService.isActiveProject(project.path) &&
      WorkspaceNavigationService.shouldPauseTeardown()) {
      WorkspaceNavigationService.setPausedForExpertChat(false);
      this.attachWorkspaceListeners();
      this.fileTreeState = this.fileTreeVm.uiState;
      this.previewState = this.copyPreviewState(this.previewVm.uiState);
      this.previewVm.setMarkerProvider(() => {
        return this.requirementVm.getMarkersForCurrentPage();
      });
      this.previewVm.bridge.setPreviewContextHandler((snapshot: PreviewContextSnapshot) => {
        this.requirementVm.updatePreviewContext(snapshot);
      });
      this.previewVm.bridge.setElementSelectedHandler((payload: PreviewElementPayload) => {
        this.handlePreviewElementSelected(payload);
      });
      this.previewVm.bridge.setElementMenuHandler((payload: PreviewElementPayload) => {
        this.handlePreviewElementMenu(payload);
      });
      this.syncChatUi();
      this.syncRequirementUi();
      this.syncPreviewUi();
      LaunchIntentService.onPendingPackage(() => {
        this.tryOpenPendingPackage();
      });
      this.tryOpenPendingPackage();
      return;
    }

    WorkspaceNavigationService.markActiveProject(project.path);
    this.activeTab = this.isPreviewMode ? 'preview' : 'create';
    this.fileTreeState = this.fileTreeVm.uiState;
    this.previewState = this.copyPreviewState(this.previewVm.uiState);
    this.attachWorkspaceListeners();
    this.fileTreeVm.start(project.path, project.exportMode);
    if (this.activeTab === 'preview') {
      this.fileTreeVm.setSidebarVisible(false);
    }
    this.previewVm.start(project.path);
    this.previewVm.openInitialPageIfExists().then(() => {
      this.syncPreviewUi();
    }).catch((error: Error) => {
      hilog.warn(DOMAIN, TAG, 'openInitialPageIfExists failed: %{public}s', error.message);
      this.syncPreviewUi();
    });
    this.previewVm.setMarkerProvider(() => {
      return this.requirementVm.getMarkersForCurrentPage();
    });
    this.previewVm.bridge.setPreviewContextHandler((snapshot: PreviewContextSnapshot) => {
      this.requirementVm.updatePreviewContext(snapshot);
    });
    this.previewVm.bridge.setElementSelectedHandler((payload: PreviewElementPayload) => {
      this.handlePreviewElementSelected(payload);
    });
    this.previewVm.bridge.setElementMenuHandler((payload: PreviewElementPayload) => {
      this.handlePreviewElementMenu(payload);
    });
    this.requirementVm.start(project.path, project.exportMode === 'preview').then(() => {
      this.syncRequirementUi();
    }).catch((error: Error) => {
      hilog.error(DOMAIN, TAG, 'requirements start failed: %{public}s', error.message);
    });
    this.applyPreviewInteractionMode(this.activeTab);
    this.chatVm.start(project.path, project.name, project.exportMode === 'preview').then(() => {
      this.syncChatUi();
    }).catch((error: Error) => {
      hilog.error(DOMAIN, TAG, 'chat start failed: %{public}s', error.message);
    });
    this.syncedPagePath = this.previewVm.uiState.pagePath;
    this.syncPreviewUi();
    LaunchIntentService.onPendingPackage(() => {
      this.tryOpenPendingPackage();
    });
    this.tryOpenPendingPackage();
  }

  private schedulePanelLayoutAnimation(): void {
    setTimeout(() => {
      this.panelLayoutAnimated = true;
    }, 0);
  }

  private getPanelLayoutAnimation(): AnimateParam {
    return this.panelLayoutAnimated ? SIDEBAR_ANIMATION : PANEL_LAYOUT_INSTANT;
  }

  private attachWorkspaceListeners(): void {
    this.chatVm.clearUiListeners();
    this.fileTreeVm.clearUiListeners();
    this.requirementVm.clearUiListeners();
    if (this.previewUiListener !== null) {
      this.previewVm.offUiChanged(this.previewUiListener);
    }
    this.chatVm.onUiChanged(() => {
      this.syncChatUi();
    });
    this.previewUiListener = () => {
      this.syncPreviewUi();
    };
    this.previewVm.onUiChanged(this.previewUiListener);
    this.chatVm.onFilesWritten((count: number) => {
      this.showToast(`已写入 ${count} 个文件，左侧文件树已更新`);
    });
    this.fileTreeVm.onUiChanged(() => {
      this.fileTreeRefreshKey = this.fileTreeVm.uiState.treeRevision;
      this.fileTreeState = this.fileTreeVm.uiState;
      this.previewVm.onProjectFilesChanged(this.chatIsStreaming);
      this.previewVm.syncPreviewPageWithDisk().then(() => {
        this.syncPreviewUi();
      }).catch((error: Error) => {
        hilog.warn(DOMAIN, TAG, 'syncPreviewPageWithDisk failed: %{public}s', error.message);
      });
    });
    this.requirementVm.onUiChanged(() => {
      this.syncRequirementUi();
    });
  }

  aboutToDisappear(): void {
    if (this.previewUiListener !== null) {
      this.previewVm.offUiChanged(this.previewUiListener);
      this.previewUiListener = null;
    }
    LaunchIntentService.clearListeners();
    if (WorkspaceNavigationService.shouldPauseTeardown()) {
      this.chatVm.clearUiListeners();
      this.fileTreeVm.clearUiListeners();
      this.requirementVm.clearUiListeners();
      this.previewVm.bridge.setElementSelectedHandler(null);
      this.previewVm.bridge.setElementMenuHandler(null);
      this.previewVm.bridge.setPreviewContextHandler(null);
      return;
    }
    WorkspaceExitGuardService.unregister();
    WorkspaceNavigationService.clear();
    this.previewVm.bridge.setElementSelectedHandler(null);
    this.previewVm.bridge.setElementMenuHandler(null);
    this.previewVm.bridge.setPreviewContextHandler(null);
    this.previewVm.setMarkerProvider(null);
    this.requirementVm.clearUiListeners();
    this.chatVm.stop();
    this.fileTreeVm.stop();
    this.previewVm.stop();
    this.requirementVm.stop();
  }

  private copyPreviewState(source: PreviewUiState): PreviewUiState {
    const next = new PreviewUiState();
    next.pagePath = source.pagePath;
    next.previewMode = source.previewMode;
    next.projectRoot = source.projectRoot;
    next.contentRevision = source.contentRevision;
    next.loadRequestRevision = source.loadRequestRevision;
    next.isLoading = source.isLoading;
    next.hasOverride = source.hasOverride;
    next.interactionMode = source.interactionMode;
    next.selectElementMode = source.selectElementMode;
    next.requirementMarkersVisible = source.requirementMarkersVisible;
    next.previewConfigRevision = source.previewConfigRevision;
    next.canvasPages = source.canvasPages.slice();
    return next;
  }

  private syncRequirementUi(): void {
    this.requirementState = this.requirementVm.uiState;
    this.requirementRefreshKey = this.requirementVm.uiState.revision;
  }

  private applyPreviewInteractionMode(tab: WorkspaceTab): void {
    this.previewVm.setInteractionMode(tab);
    if (tab !== 'requirements') {
      this.previewVm.setSelectElementMode(false);
    }
    if (this.previewVm.uiState.previewMode !== 'page') {
      this.previewVm.setPreviewMode('page');
    }
  }

  private handleTabSwitch(tab: WorkspaceTab): void {
    animateTo(SIDEBAR_ANIMATION, () => {
      this.activeTab = tab;
      this.applyPreviewInteractionMode(tab);
      if (tab === 'create') {
        this.fileTreeVm.setSidebarVisible(true);
        this.chatPanelVisible = true;
      } else if (tab === 'requirements' || tab === 'preview') {
        this.fileTreeVm.setSidebarVisible(false);
      }
    });
  }

  private getRightPanelWidth(): number {
    if (this.activeTab === 'create') {
      return this.chatPanelVisible ? this.createChatWidth : 0;
    }
    if (this.activeTab === 'requirements') {
      return this.requirementsPanelWidth;
    }
    return 0;
  }

  private shouldRenderRightPanelRegion(): boolean {
    return this.activeTab === 'create' || this.activeTab === 'requirements';
  }

  private getHostAbilityContext(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  private handleOpenInBrowser(relativePath: string): void {
    this.fileTreeVm.openInDefaultBrowser(relativePath, this.getHostAbilityContext()).catch((error: Error) => {
      this.showError(error);
    });
  }

  private handleOpenPreviewInBrowser(): void {
    this.handleOpenInBrowser(this.previewState.pagePath);
  }

  private canResizeFileTree(): boolean {
    return this.fileTreeState.sidebarVisible && this.activeTab === 'create';
  }

  private canResizeRightPanel(): boolean {
    return this.getRightPanelWidth() > 0;
  }

  private handleRenameNode(relativePath: string): void {
    this.fileTreeVm.selectNode(relativePath);
    this.handleRename();
  }

  private handleDeleteNode(relativePath: string): void {
    this.fileTreeVm.selectNode(relativePath);
    this.handleDelete();
  }

  private handleNodeOpen(relativePath: string): void {
    this.fileTreeVm.selectNode(relativePath);
    this.previewVm.openFromFileTree(relativePath);
  }

  private handlePreviewElementSelected(payload: PreviewElementPayload): void {
    if (this.isPreviewMode) {
      return;
    }
    if (this.activeTab === 'requirements' && this.previewState.selectElementMode) {
      const item = this.requirementVm.createFromElementPayload(payload);
      this.requirementVm.beginNewRequirement(item);
      this.showToast('已创建元素需求，请填写详情并保存');
      return;
    }
    if (this.activeTab === 'create' && this.previewState.selectElementMode) {
      this.showToast(`已选取元素：${payload.label}`);
    }
  }

  private handlePreviewElementMenu(payload: PreviewElementPayload): void {
    if (this.activeTab !== 'requirements' || this.isPreviewMode) {
      return;
    }
    const item = this.requirementVm.createFromElementPayload(payload);
    this.requirementVm.beginNewRequirement(item);
    this.showToast('已创建需求，请填写详情并保存');
  }

  private handleCreatePageRequirement(): void {
    if (this.isPreviewMode) {
      return;
    }
    const item = this.requirementVm.createFromCurrentPreviewContext();
    this.requirementVm.beginNewRequirement(item);
    this.showToast('已创建页面需求');
  }

  private handleAddRequirementFromContext(): void {
    if (this.isPreviewMode) {
      return;
    }
    const item = this.requirementVm.createFromCurrentPreviewContext();
    this.requirementVm.beginNewRequirement(item);
    this.showToast('已根据当前预览上下文创建需求');
  }

  /** 将 PreviewViewModel 状态同步到 @State，驱动 PreviewPanel 重绘 */
  private syncPreviewUi(): void {
    if (this.previewSyncScheduled) {
      return;
    }
    this.previewSyncScheduled = true;
    setTimeout(() => {
      this.previewSyncScheduled = false;
      const source = this.previewVm.uiState;
      this.previewState = this.copyPreviewState(source);
      this.previewRefreshKey = source.loadRequestRevision;
      this.syncedPagePath = source.pagePath;
    }, 0);
  }

  /** 将 ChatViewModel 状态同步到 @State，驱动 ChatPanel 重绘 */
  private syncChatUi(): void {
    const state = this.chatVm.uiState;
    this.chatIsStreaming = state.isStreaming;
    if (this.lastSyncedStreaming !== state.isStreaming) {
      this.lastSyncedStreaming = state.isStreaming;
      this.fileTreeVm.setAutoRefreshEnabled(state.isStreaming);
    }
    if (state.isStreaming && state.revision === this.chatRefreshKey) {
      this.chatStreamTailLength = this.chatVm.getStreamTailLength();
      this.chatStepRevision = this.chatVm.getStepRevision();
      return;
    }
    this.chatMessages = state.messages.slice();
    this.chatRefreshKey = state.revision;
    this.chatShowWritePermission = state.showWritePermissionDialog;
    this.chatPendingWriteCount = state.pendingWriteFiles.length;
    this.chatStreamTailLength = this.chatVm.getStreamTailLength();
    this.chatStepRevision = this.chatVm.getStepRevision();
  }

  private handleSave(): void {
    if (this.isSaving || this.isPreviewMode || this.isExporting) {
      return;
    }
    this.isSaving = true;
    this.requirementVm.persistAll().then(() => {
      return this.projectVm.saveCurrentProject();
    }).then(() => {
      this.isSaving = false;
      this.showToast('项目已保存');
    }).catch((error: Error) => {
      this.isSaving = false;
      if (error.message !== '已取消保存') {
        this.showError(error);
      }
    });
  }

  private handleExportPreview(): void {
    if (this.isExporting || this.isSaving || this.isPreviewMode) {
      return;
    }
    this.isExporting = true;
    this.projectVm.exportPreviewPackage().then(() => {
      this.isExporting = false;
      this.showToast('预览包已导出');
    }).catch((error: Error) => {
      this.isExporting = false;
      if (error.message !== '已取消导出') {
        this.showError(error);
      }
    });
  }

  private handleExportTemplate(): void {
    if (this.isExporting || this.isSaving || this.isPreviewMode) {
      return;
    }
    this.openNameDialog(
      $r('app.string.export_template_name_title'),
      $r('app.string.export_template_name_hint'),
      this.projectName,
      $r('app.string.export_template_confirm'),
      (name: string) => {
        this.isExporting = true;
        this.projectVm.exportTemplatePackage(name).then(() => {
          this.isExporting = false;
          this.showToast('模板包已导出');
        }).catch((error: Error) => {
          this.isExporting = false;
          if (error.message !== '已取消导出') {
            this.showError(error);
          }
        });
      }
    );
  }

  private handleExportHtmlZip(): void {
    if (this.isExporting || this.isSaving || this.isPreviewMode) {
      return;
    }
    this.isExporting = true;
    this.projectVm.exportHtmlZip().then(() => {
      this.isExporting = false;
      this.showToast('HTML ZIP 已导出');
    }).catch((error: Error) => {
      this.isExporting = false;
      if (error.message !== '已取消导出') {
        this.showError(error);
      }
    });
  }

  /** 外部双击 .protope / .protopep / .protopet 打开时切换项目 */
  private tryOpenPendingPackage(): void {
    const uri = LaunchIntentService.consumePendingPackageUri();
    if (uri.length === 0 || this.isSaving) {
      return;
    }
    if (this.chatVm.uiState.isStreaming) {
      this.showToast('AI 正在生成中，请等待完成或停止后再打开');
      return;
    }
    this.isSaving = true;
    this.projectVm.importPackageFromUri(uri).then(() => {
      this.isSaving = false;
      this.getUIContext().getRouter().replaceUrl({ url: 'pages/Workspace' }).catch((error: BusinessError) => {
        hilog.error(DOMAIN, TAG, 'replaceUrl after import failed: %{public}d', error.code);
      });
    }).catch((error: Error) => {
      this.isSaving = false;
      this.showError(error);
    });
  }

  private showToast(message: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({ message: message, duration: 2500 });
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'showToast failed');
    }
  }

  private showError(error: Error): void {
    hilog.error(DOMAIN, TAG, 'operation failed: %{public}s', error.message);
    this.showToast(error.message.length > 0 ? error.message : '操作失败');
  }

  private openNameDialog(
    title: ResourceStr,
    placeholder: ResourceStr,
    initialValue: string,
    confirmLabel: ResourceStr,
    onConfirm: (name: string) => void
  ): void {
    this.nameDialogController = new CustomDialogController({
      builder: NameInputDialog({
        title: title,
        placeholder: placeholder,
        initialValue: initialValue,
        confirmLabel: confirmLabel,
        onConfirm: onConfirm
      }),
      autoCancel: true,
      alignment: DialogAlignment.Center,
      customStyle: true,
      width: 320,
      cornerRadius: 12,
      backgroundColor: $r('app.color.card_background'),
      maskColor: 0x66000000
    });
    this.nameDialogController.open();
  }

  private handleCreateFile(): void {
    const defaultName: string = `page-${Date.now()}.html`;
    this.openNameDialog(
      $r('app.string.filetree_new_file_title'),
      $r('app.string.filetree_new_file_hint'),
      defaultName,
      $r('app.string.dialog_confirm'),
      (name: string) => {
        this.fileTreeVm.createFile(name).catch((error: Error) => {
          this.showError(error);
        });
      }
    );
  }

  private handleCreateFolder(): void {
    this.openNameDialog(
      $r('app.string.filetree_new_folder_title'),
      $r('app.string.filetree_new_folder_hint'),
      'assets',
      $r('app.string.dialog_confirm'),
      (name: string) => {
        this.fileTreeVm.createFolder(name).catch((error: Error) => {
          this.showError(error);
        });
      }
    );
  }

  private handleRename(): void {
    const currentName = this.fileTreeVm.getSelectedName();
    if (currentName.length === 0) {
      this.showToast('请先选择文件或文件夹');
      return;
    }
    this.openNameDialog(
      $r('app.string.filetree_rename_title'),
      $r('app.string.filetree_rename_hint'),
      currentName,
      $r('app.string.dialog_confirm'),
      (name: string) => {
        this.fileTreeVm.renameSelected(name).catch((error: Error) => {
          this.showError(error);
        });
      }
    );
  }

  private handleDelete(): void {
    const selectedName = this.fileTreeVm.getSelectedName();
    if (selectedName.length === 0) {
      this.showToast('请先选择文件或文件夹');
      return;
    }
    try {
      this.getUIContext().getPromptAction().showDialog({
        title: $r('app.string.filetree_delete_title'),
        message: '确定删除「' + selectedName + '」？此操作不可撤销。',
        buttons: [
          { text: $r('app.string.dialog_cancel'), color: '#666666' },
          { text: $r('app.string.filetree_delete_confirm'), color: '#D32F2F' }
        ]
      }).then((result) => {
        if (result.index === 1) {
          this.fileTreeVm.deleteSelected().catch((error: Error) => {
            this.showError(error);
          });
        }
      });
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'showDialog failed');
    }
  }

  private handleUpload(): void {
    this.fileTreeVm.uploadFiles().then((count: number) => {
      this.showToast(`已上传 ${count} 个文件`);
    }).catch((error: Error) => {
      this.showError(error);
    });
  }

  private hasUnsavedChanges(): boolean {
    if (this.isPreviewMode) {
      return false;
    }
    const project = AppState.getInstance().currentProject;
    if (project === null) {
      return false;
    }
    const neverSaved = project.documentPath === null || project.documentPath.length === 0;
    return neverSaved ||
      this.previewVm.uiState.hasOverride ||
      this.requirementVm.uiState.isDirty;
  }

  private confirmWorkspaceExit(): Promise<boolean> {
    if (this.chatVm.uiState.isStreaming) {
      this.showToast('AI 正在生成中，请等待完成或停止后再返回');
      return Promise.resolve(false);
    }
    if (!this.hasUnsavedChanges()) {
      return Promise.resolve(true);
    }
    return new Promise((resolve: (value: boolean) => void) => {
      try {
        this.getUIContext().getPromptAction().showDialog({
          title: $r('app.string.workspace_unsaved_title'),
          message: $r('app.string.workspace_unsaved_message'),
          buttons: [
            { text: $r('app.string.workspace_unsaved_save'), color: '#000000' },
            { text: $r('app.string.workspace_unsaved_discard'), color: '#666666' },
            { text: $r('app.string.dialog_cancel'), color: '#666666' }
          ]
        }).then((result) => {
          if (result.index === 0) {
            this.saveProjectForExit().then((saved: boolean) => {
              resolve(saved);
            });
          } else if (result.index === 1) {
            resolve(true);
          } else {
            resolve(false);
          }
        });
      } catch (error) {
        hilog.error(DOMAIN, TAG, 'showDialog failed');
        resolve(false);
      }
    });
  }

  private saveProjectForExit(): Promise<boolean> {
    if (this.isSaving || this.isExporting) {
      return Promise.resolve(false);
    }
    this.isSaving = true;
    return this.requirementVm.persistAll().then(() => {
      return this.projectVm.saveCurrentProject();
    }).then(() => {
      this.isSaving = false;
      return true;
    }).catch((error: Error) => {
      this.isSaving = false;
      if (error.message !== '已取消保存') {
        this.showError(error);
      }
      return false;
    });
  }

  private finishBackNavigation(): void {
    WindowChromeService.restoreMainWindowAfterWorkspace().catch((error: Error) => {
      hilog.warn(DOMAIN, TAG, 'restore window failed: %{public}s', error.message);
    });
    WorkspaceNavigationService.clear();
    try {
      this.getUIContext().getRouter().back();
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'router back failed');
      this.showToast('无法返回');
    }
  }

  onBackPress(): boolean {
    this.handleBack();
    return true;
  }

  private handleBack(): void {
    this.confirmWorkspaceExit().then((canExit: boolean) => {
      if (canExit) {
        this.finishBackNavigation();
      }
    });
  }

  private handleOpenExpertChat(): void {
    if (this.chatVm.uiState.isStreaming) {
      this.showToast('AI 正在生成中，请等待完成或停止后再切换');
      return;
    }
    WorkspaceNavigationService.setPausedForExpertChat(true);
    this.getUIContext().getRouter().pushUrl({ url: 'pages/ExpertChat' }).catch((error: BusinessError) => {
      WorkspaceNavigationService.setPausedForExpertChat(false);
      hilog.error(DOMAIN, TAG, 'navigate expert chat failed: %{public}d', error.code);
      this.showToast('无法打开专家沟通');
    });
  }

  private clampCreateFileTreeWidth(width: number): number {
    if (width < CREATE_FILE_TREE_MIN) {
      return CREATE_FILE_TREE_MIN;
    }
    if (width > CREATE_FILE_TREE_MAX) {
      return CREATE_FILE_TREE_MAX;
    }
    return width;
  }

  private clampCreateChatWidth(width: number): number {
    if (width < CREATE_CHAT_MIN) {
      return CREATE_CHAT_MIN;
    }
    if (width > CREATE_CHAT_MAX) {
      return CREATE_CHAT_MAX;
    }
    return width;
  }

  private beginFileTreeResize(): void {
    this.fileTreeDragStartWidth = this.createFileTreeWidth;
  }

  private updateFileTreeResize(offsetX: number): void {
    this.createFileTreeWidth = this.clampCreateFileTreeWidth(this.fileTreeDragStartWidth + offsetX);
  }

  private beginChatResize(): void {
    this.chatDragStartWidth = this.createChatWidth;
  }

  private updateChatResize(offsetX: number): void {
    // 向右拖增大对话区，向左拖减小
    this.createChatWidth = this.clampCreateChatWidth(this.chatDragStartWidth - offsetX);
  }

  private clampRequirementsPanelWidth(width: number): number {
    if (width < REQUIREMENTS_PANEL_MIN) {
      return REQUIREMENTS_PANEL_MIN;
    }
    if (width > REQUIREMENTS_PANEL_MAX) {
      return REQUIREMENTS_PANEL_MAX;
    }
    return width;
  }

  private beginRequirementsResize(): void {
    this.requirementsDragStartWidth = this.requirementsPanelWidth;
  }

  private updateRequirementsResize(offsetX: number): void {
    this.requirementsPanelWidth = this.clampRequirementsPanelWidth(this.requirementsDragStartWidth - offsetX);
  }

  @LocalBuilder
  ResourceManagerMenuBuilder() {
    Menu() {
      MenuItem({ content: $r('app.string.filetree_new_file') })
        .enabled(!this.fileTreeState.isReadOnly)
        .onClick(() => {
          this.handleCreateFile();
        })
      MenuItem({ content: $r('app.string.filetree_new_folder') })
        .enabled(!this.fileTreeState.isReadOnly)
        .onClick(() => {
          this.handleCreateFolder();
        })
      MenuItem({ content: $r('app.string.filetree_upload') })
        .enabled(!this.fileTreeState.isReadOnly)
        .onClick(() => {
          this.handleUpload();
        })
      MenuItem({ content: $r('app.string.filetree_rename') })
        .enabled(!this.fileTreeState.isReadOnly)
        .onClick(() => {
          this.handleRename();
        })
    }
  }

  @LocalBuilder
  ExportMenuBuilder() {
    Menu() {
      MenuItem({ content: $r('app.string.export_preview_package') })
        .onClick(() => {
          this.handleExportPreview();
        })
      MenuItem({ content: $r('app.string.export_template_package') })
        .onClick(() => {
          this.handleExportTemplate();
        })
      MenuItem({ content: $r('app.string.export_html_zip') })
        .onClick(() => {
          this.handleExportHtmlZip();
        })
    }
  }

  @Builder
  CapsuleTabItem(label: ResourceStr, tab: WorkspaceTab, enabled: boolean) {
    Button(label)
      .type(ButtonType.Normal)
      .fontSize(13)
      .height(28)
      .padding({ left: 14, right: 14 })
      .borderRadius(14)
      .backgroundColor(this.activeTab === tab ? $r('app.color.accent') : Color.Transparent)
      .fontColor(this.activeTab === tab ? Color.White : $r('app.color.primary_text'))
      .enabled(enabled)
      .onClick(() => {
        if (enabled) {
          this.handleTabSwitch(tab);
        }
      })
  }

  @Builder
  WorkspaceSecondaryBar() {
    Row({ space: 4 }) {
      IconButton({
        icon: this.fileTreeState.sidebarVisible ?
          $r('sys.symbol.arrow_left_to_line') :
          $r('sys.symbol.arrow_right_to_line'),
        useSymbol: true,
        accessibilityLabel: $r('app.string.workspace_resource_manager'),
        action: () => {
          animateTo(SIDEBAR_ANIMATION, () => {
            this.fileTreeVm.toggleSidebar();
          });
        }
      })

      Text(this.projectName)
        .fontSize(14)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.primary_text'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .constraintSize({ maxWidth: 240 })

      Blank().layoutWeight(1)

      Row({ space: 0 }) {
        if (this.isPreviewMode) {
          this.CapsuleTabItem($r('app.string.workspace_tab_preview'), 'preview', true)
        } else {
          this.CapsuleTabItem($r('app.string.workspace_tab_create'), 'create', true)
          this.CapsuleTabItem($r('app.string.workspace_tab_requirements'), 'requirements', true)
          this.CapsuleTabItem($r('app.string.workspace_tab_preview'), 'preview', true)
        }
      }
      .padding(2)
      .backgroundColor($r('app.color.card_background'))
      .borderRadius(16)
      .border({ width: 1, color: $r('app.color.divider') })

      if (!this.isPreviewMode && this.activeTab === 'create') {
        IconButton({
          icon: this.chatPanelVisible ?
            $r('sys.symbol.arrow_right_to_line') :
            $r('sys.symbol.arrow_left_to_line'),
          useSymbol: true,
          accessibilityLabel: $r('app.string.workspace_chat_panel'),
          action: () => {
            animateTo(SIDEBAR_ANIMATION, () => {
              this.chatPanelVisible = !this.chatPanelVisible;
            });
          }
        })
      }
    }
    .width('100%')
    .padding({ left: 8, right: 8, top: 4, bottom: 4 })
    .backgroundColor($r('app.color.page_background'))
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  PanelPlaceholder(title: ResourceStr, hint: ResourceStr) {
    Column({ space: 8 }) {
      Text(title)
        .fontSize(14)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.primary_text'))
      Text(hint)
        .fontSize(12)
        .fontColor($r('app.color.secondary_text'))
    }
    .width('100%')
    .height('100%')
    .padding(16)
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
    .backgroundColor($r('app.color.card_background'))
  }

  @Builder
  FileTreeSidebar(panelWidth: number) {
    Column() {
      Row({ space: 4 }) {
        Text($r('app.string.workspace_resource_manager'))
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.primary_text'))
          .layoutWeight(1)

        IconButton({
          icon: $r('sys.media.ohos_ic_public_more'),
          isEnabled: !this.fileTreeState.isReadOnly,
          hasMenu: true,
          accessibilityLabel: $r('app.string.workspace_resource_manager_more'),
          menuBuilder: this.ResourceManagerMenuBuilder,
          action: () => {
          }
        })
      }
      .width('100%')
      .padding({ left: 12, right: 8, top: 8, bottom: 4 })
      .alignItems(VerticalAlign.Center)

      Row() {
        FileTreePanel({
          uiState: this.fileTreeState,
          refreshKey: this.fileTreeRefreshKey,
          onNodeSelect: (path: string) => {
            this.fileTreeVm.selectNode(path);
          },
          onNodeOpen: (path: string) => {
            this.handleNodeOpen(path);
          },
          onNodeToggle: (path: string) => {
            this.fileTreeVm.toggleExpand(path);
          },
          onOpenInBrowser: (path: string) => {
            this.handleOpenInBrowser(path);
          },
          onRenameNode: (path: string) => {
            this.handleRenameNode(path);
          },
          onDeleteNode: (path: string) => {
            this.handleDeleteNode(path);
          }
        })
          .layoutWeight(1)
          .height('100%')
      }
      .layoutWeight(1)
      .width('100%')
      .height('100%')
      .alignItems(VerticalAlign.Top)
    }
    .width(panelWidth)
    .height('100%')
    .backgroundColor($r('app.color.card_background'))
  }

  @Builder
  AnimatedFileTreeRegion(panelWidth: number) {
    Column() {
      if (this.fileTreeState.sidebarVisible) {
        this.FileTreeSidebar(panelWidth)
      }
    }
    .width(this.fileTreeState.sidebarVisible ? panelWidth : 0)
    .height('100%')
    .opacity(this.fileTreeState.sidebarVisible ? 1 : 0)
    .borderRadius(WORKSPACE_PANEL_RADIUS)
    .clip(true)
    .animation(this.getPanelLayoutAnimation())
  }

  @Builder
  AnimatedRightPanelRegion() {
    Column() {
      if (this.activeTab === 'create' && this.chatPanelVisible) {
        ChatPanel({
          messages: this.chatMessages,
          isStreaming: this.chatIsStreaming,
          refreshKey: this.chatRefreshKey,
          streamTailLength: this.chatStreamTailLength,
          stepRevision: this.chatStepRevision,
          showWritePermissionDialog: this.chatShowWritePermission,
          pendingWriteFileCount: this.chatPendingWriteCount,
          readOnly: this.isPreviewMode,
          onError: (message: string) => {
            this.showToast(message);
          }
        })
      } else if (this.activeTab === 'requirements') {
        RequirementsPanel({
          uiState: this.requirementState,
          refreshKey: this.requirementRefreshKey,
          onSelect: (id: string) => {
            this.requirementVm.selectItem(id);
          },
          onCreatePage: () => {
            this.handleCreatePageRequirement();
          },
          onBackToList: () => {
            this.requirementVm.backToList();
          },
          onSave: () => {
            this.requirementVm.saveDraft().then(() => {
              this.showToast('需求已保存');
            }).catch((error: Error) => {
              this.showError(error);
            });
          },
          onDelete: () => {
            this.requirementVm.deleteSelected().then(() => {
              this.showToast('需求已删除');
            }).catch((error: Error) => {
              this.showError(error);
            });
          },
          onDeleteItem: (id: string) => {
            this.requirementVm.deleteItem(id).then(() => {
              this.showToast('需求已删除');
            }).catch((error: Error) => {
              this.showError(error);
            });
          },
          onNameChange: (value: string) => {
            this.requirementVm.setDraftName(value);
          },
          onDescriptionChange: (value: string) => {
            this.requirementVm.setDraftDescription(value);
          },
          onAddAttachment: () => {
            this.requirementVm.addAttachment().then(() => {
              this.showToast('附件已添加');
            }).catch((error: Error) => {
              this.showError(error);
            });
          },
          onRemoveAttachment: (attachmentId: string) => {
            this.requirementVm.removeAttachment(attachmentId).then(() => {
              this.showToast('附件已移除');
            }).catch((error: Error) => {
              this.showError(error);
            });
          }
        })
      }
    }
    .width(this.getRightPanelWidth())
    .height('100%')
    .opacity(this.getRightPanelWidth() > 0 ? 1 : 0)
    .borderRadius(WORKSPACE_PANEL_RADIUS)
    .clip(true)
    .backgroundColor($r('app.color.card_background'))
    .animation(this.getPanelLayoutAnimation())
  }

  @Builder
  WorkspaceMainLayout() {
    Row() {
      this.AnimatedFileTreeRegion(this.createFileTreeWidth)

      if (this.fileTreeState.sidebarVisible) {
        if (this.canResizeFileTree()) {
          HorizontalResizeHandle({
            hitWidth: WORKSPACE_RESIZE_HIT_WIDTH,
            onResizeStart: () => {
              this.beginFileTreeResize();
            },
            onResizeMove: (offsetX: number) => {
              this.updateFileTreeResize(offsetX);
            },
            onResizeEnd: () => {
            }
          })
        } else {
          Blank()
            .width(WORKSPACE_PANEL_GAP)
            .height('100%')
        }
      }

      Column() {
        Column() {
          PreviewToolbar({
            previewState: this.previewState,
            showRequirementToolbar: this.activeTab === 'requirements',
            onAddRequirementFromContext: () => {
              this.handleAddRequirementFromContext();
            },
            onOpenInBrowser: () => {
              this.handleOpenPreviewInBrowser();
            }
          })
          PreviewPanel({
            previewState: this.previewState,
            previewRefreshKey: this.previewRefreshKey,
            showToolbar: false,
            showRequirementToolbar: false,
            fusedLayout: true,
            onAddRequirementFromContext: () => {
              this.handleAddRequirementFromContext();
            }
          })
            .layoutWeight(1)
            .width('100%')
            .height('100%')
        }
        .layoutWeight(1)
        .width('100%')
        .height('100%')
        .padding({
          left: WORKSPACE_PREVIEW_INSET,
          right: WORKSPACE_PREVIEW_INSET,
          bottom: WORKSPACE_PREVIEW_INSET
        })
        .borderRadius(WORKSPACE_PANEL_RADIUS)
        .clip(true)
        .backgroundColor($r('app.color.card_background'))
      }
      .layoutWeight(1)
      .height('100%')
      .constraintSize({ minWidth: CREATE_PREVIEW_MIN })

      if (this.shouldRenderRightPanelRegion()) {
        if (this.canResizeRightPanel()) {
          HorizontalResizeHandle({
            hitWidth: WORKSPACE_RESIZE_HIT_WIDTH,
            onResizeStart: () => {
              if (this.activeTab === 'requirements') {
                this.beginRequirementsResize();
              } else {
                this.beginChatResize();
              }
            },
            onResizeMove: (offsetX: number) => {
              if (this.activeTab === 'requirements') {
                this.updateRequirementsResize(offsetX);
              } else {
                this.updateChatResize(offsetX);
              }
            },
            onResizeEnd: () => {
            }
          })
        } else if (this.getRightPanelWidth() > 0) {
          Blank()
            .width(WORKSPACE_PANEL_GAP)
            .height('100%')
        }
        this.AnimatedRightPanelRegion()
      }
    }
    .layoutWeight(1)
    .width('100%')
    .height('100%')
    .padding({
      left: WORKSPACE_OUTER_PADDING,
      right: WORKSPACE_OUTER_PADDING,
      bottom: WORKSPACE_OUTER_PADDING
    })
    .alignItems(VerticalAlign.Top)
  }

  build() {
    Column() {
      Row({ space: 4 }) {
        IconButton({
          icon: $r('sys.media.ohos_ic_public_arrow_left'),
          accessibilityLabel: $r('app.string.dialog_cancel'),
          action: () => {
            this.handleBack();
          }
        })

        Row({ space: 12 }) {
          if (!this.isPreviewMode) {
            IconButton({
              icon: $r('app.media.ic_public_save'),
              isEnabled: !this.isSaving && !this.isExporting,
              accessibilityLabel: $r('app.string.workspace_save'),
              action: () => {
                this.handleSave();
              }
            })

            IconButton({
              icon: $r('sys.symbol.arrow_up_to_line'),
              useSymbol: true,
              isEnabled: !this.isSaving && !this.isExporting,
              hasMenu: true,
              accessibilityLabel: $r('app.string.workspace_export'),
              menuBuilder: this.ExportMenuBuilder,
              action: () => {
              }
            })
          }

          IconButton({
            icon: $r('app.media.ellipsis_bubble'),
            accessibilityLabel: $r('app.string.expert_chat_title'),
            action: () => {
              this.handleOpenExpertChat();
            }
          })

          SettingsIconButton()
        }
        .height(APP_NAV_BAR_HEIGHT)
        .alignItems(VerticalAlign.Center)

        Blank()
          .layoutWeight(1)
          .height('100%')
          .gesture(
            PanGesture({ direction: PanDirection.Horizontal, distance: 1 })
              .onActionStart(() => {
                WindowChromeService.startMovingWindow();
              })
          )

        TitleButtonReserve()
      }
      .width('100%')
      .height(APP_NAV_BAR_HEIGHT)
      .padding({ left: 8, right: 0 })
      .alignItems(VerticalAlign.Center)
      .backgroundColor($r('app.color.page_background'))

      this.WorkspaceSecondaryBar()

      this.WorkspaceMainLayout()
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.page_background'))
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }
}
