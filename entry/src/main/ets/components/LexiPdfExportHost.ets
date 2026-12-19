import { webview } from '@kit.ArkWeb';
import { LexiPdfExportRenderer } from '../core/LexiPdfExportRenderer';

class LexiPdfExportBridge {
  ready(jobId: string): void {
    LexiPdfExportRenderer.complete(jobId);
  }
}

/** Off-screen ArkWeb surface mounted on demand to render rich vector A4 PDFs with offline KaTeX. */
@Component
export struct LexiPdfExportHost {
  private controller: webview.WebviewController = new webview.WebviewController();
  private bridge: LexiPdfExportBridge = new LexiPdfExportBridge();

  aboutToDisappear(): void {
    LexiPdfExportRenderer.unregister(this.controller);
  }

  build() {
    Web({ src: $rawfile('lexi-math/pdf-export.html'), controller: this.controller, renderMode: RenderMode.ASYNC_RENDER })
      .width(720)
      .height(1024)
      .opacity(0.01)
      .hitTestBehavior(HitTestMode.None)
      .javaScriptAccess(true)
      .fileAccess(false)
      .blockNetwork(true)
      .onlineImageAccess(false)
      .domStorageAccess(false)
      .javaScriptProxy({ object: this.bridge, name: 'lexiPdfBridge', methodList: ['ready'], controller: this.controller })
      .onPageEnd((): void => { LexiPdfExportRenderer.register(this.controller); })
      .onRenderExited((): void => { LexiPdfExportRenderer.unregister(this.controller); })
  }
}
