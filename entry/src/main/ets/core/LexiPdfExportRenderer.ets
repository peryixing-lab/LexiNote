import { webview } from '@kit.ArkWeb';

class LexiPdfPendingJob {
  id: string = '';
  resolve: (ready: boolean) => void = (_ready: boolean): void => {};
  timer: number = -1;
}

class LexiPdfWaiter {
  resolve: (ready: boolean) => void = (_ready: boolean): void => {};
  timer: number = -1;
}

/**
 * Coordinates the on-demand off-screen ArkWeb host that turns offline HTML + KaTeX
 * into paginated vector A4 PDFs via `WebviewController.createPdf()`.
 */
export class LexiPdfExportRenderer {
  private static controller: webview.WebviewController | undefined = undefined;
  private static waiters: LexiPdfWaiter[] = [];
  private static activeJob: LexiPdfPendingJob | undefined = undefined;
  private static seq: number = 0;

  static register(controller: webview.WebviewController): void {
    LexiPdfExportRenderer.controller = controller;
    const pending = LexiPdfExportRenderer.waiters.slice();
    LexiPdfExportRenderer.waiters = [];
    for (let i = 0; i < pending.length; i++) {
      if (pending[i].timer >= 0) { clearTimeout(pending[i].timer); }
      pending[i].resolve(true);
    }
  }

  static unregister(controller: webview.WebviewController): void {
    if (LexiPdfExportRenderer.controller === controller) {
      LexiPdfExportRenderer.controller = undefined;
    }
    if (LexiPdfExportRenderer.activeJob) {
      const job = LexiPdfExportRenderer.activeJob;
      LexiPdfExportRenderer.activeJob = undefined;
      if (job.timer >= 0) { clearTimeout(job.timer); }
      job.resolve(false);
    }
  }

  static complete(jobId: string): void {
    const job = LexiPdfExportRenderer.activeJob;
    if (!job || job.id !== jobId) { return; }
    LexiPdfExportRenderer.activeJob = undefined;
    if (job.timer >= 0) { clearTimeout(job.timer); }
    job.resolve(true);
  }

  static resetForTests(): void {
    LexiPdfExportRenderer.controller = undefined;
    LexiPdfExportRenderer.waiters = [];
    if (LexiPdfExportRenderer.activeJob) {
      if (LexiPdfExportRenderer.activeJob.timer >= 0) { clearTimeout(LexiPdfExportRenderer.activeJob.timer); }
      LexiPdfExportRenderer.activeJob = undefined;
    }
  }

  private static async waitForController(timeoutMs: number): Promise<webview.WebviewController | undefined> {
    if (LexiPdfExportRenderer.controller) {
      return LexiPdfExportRenderer.controller;
    }
    AppStorage.setOrCreate('lexiPdfExportNeeded', true);
    const ready = await new Promise<boolean>((resolve: (ok: boolean) => void): void => {
      const waiter = new LexiPdfWaiter();
      waiter.resolve = resolve;
      waiter.timer = setTimeout((): void => {
        LexiPdfExportRenderer.waiters = LexiPdfExportRenderer.waiters.filter((item: LexiPdfWaiter): boolean => item !== waiter);
        resolve(false);
      }, timeoutMs);
      LexiPdfExportRenderer.waiters.push(waiter);
    });
    return ready ? LexiPdfExportRenderer.controller : undefined;
  }

  static async renderToPdfBytes(bodyHtml: string, timeoutMs: number = 8000): Promise<Uint8Array | undefined> {
    const controller = await LexiPdfExportRenderer.waitForController(4000);
    if (!controller) {
      return undefined;
    }
    LexiPdfExportRenderer.seq += 1;
    const jobId = `pdf-${Date.now()}-${LexiPdfExportRenderer.seq}`;
    const rendered = await new Promise<boolean>((resolve: (ok: boolean) => void): void => {
      const job = new LexiPdfPendingJob();
      job.id = jobId;
      job.resolve = resolve;
      job.timer = setTimeout((): void => {
        if (LexiPdfExportRenderer.activeJob === job) {
          LexiPdfExportRenderer.activeJob = undefined;
        }
        resolve(false);
      }, timeoutMs);
      LexiPdfExportRenderer.activeJob = job;
      const script = `window.lexiRenderPdf && window.lexiRenderPdf(${JSON.stringify(jobId)}, ${JSON.stringify(bodyHtml)})`;
      controller.runJavaScript(script).catch((): void => {
        if (LexiPdfExportRenderer.activeJob === job) {
          LexiPdfExportRenderer.activeJob = undefined;
          if (job.timer >= 0) { clearTimeout(job.timer); }
          resolve(false);
        }
      });
    });
    if (!rendered || LexiPdfExportRenderer.controller !== controller) {
      return undefined;
    }
    try {
      const config: webview.PdfConfiguration = {
        width: 8.27,
        height: 11.69,
        marginTop: 0.55,
        marginBottom: 0.55,
        marginLeft: 0.55,
        marginRight: 0.55,
        scale: 1.0,
        shouldPrintBackground: true
      };
      const pdfData = await controller.createPdf(config);
      const bytes = pdfData.pdfArrayBuffer();
      return bytes && bytes.byteLength > 0 ? bytes : undefined;
    } catch (_error) {
      return undefined;
    }
  }
}
