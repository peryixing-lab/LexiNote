import { textToSpeech } from '@kit.CoreSpeechKit';
import { util } from '@kit.ArkTS';

export class LexiReadAloudSnapshot {
  state: string = 'idle';
  message: string = '';
  progress: number = 0;
  total: number = 0;
}

/**
 * Reads a note with the system's offline Text-to-Speech engine. The note text is
 * split into small requests so long documents never exceed the documented 10,000
 * character limit. Uses only API 26.0.0 and earlier CoreSpeechKit capabilities.
 */
export class LexiNoteSpeech {
  private static sessions: Set<LexiNoteSpeech> = new Set<LexiNoteSpeech>();
  private static foregroundWindows: Set<string> = new Set<string>();
  private static readonly CHUNK_LIMIT: number = 2400;
  private engine: textToSpeech.TextToSpeechEngine | undefined = undefined;
  private listener: (snapshot: LexiReadAloudSnapshot) => void = (_snapshot: LexiReadAloudSnapshot): void => {};
  private generation: number = 0;
  private disposed: boolean = false;
  private sessionId: string = '';
  private chunks: string[] = [];
  private index: number = 0;
  private state: string = 'idle';
  private startedAudio: boolean = false;
  private readyTimer: number = -1;

  static supported(): boolean {
    try { return canIUse('SystemCapability.AI.TextToSpeech'); } catch { return false; }
  }

  private active(): boolean {
    return this.state === 'starting' || this.state === 'speaking';
  }

  private current(generation: number): boolean {
    return !this.disposed && generation === this.generation && this.active();
  }

  private currentRequestId(): string {
    return `${this.sessionId}p${this.index}`;
  }

  private emit(message: string): void {
    if (this.disposed) { return; }
    const snapshot = new LexiReadAloudSnapshot();
    snapshot.state = this.state;
    snapshot.progress = this.index;
    snapshot.total = this.chunks.length;
    snapshot.message = message;
    try { this.listener(snapshot); } catch {}
  }

  private clearReadyTimer(): void {
    if (this.readyTimer >= 0) { clearTimeout(this.readyTimer); this.readyTimer = -1; }
  }

  private release(cancel: boolean): void {
    LexiNoteSpeech.sessions.delete(this);
    this.clearReadyTimer();
    const engine = this.engine;
    this.engine = undefined;
    if (!engine) { return; }
    if (cancel) { try { engine.stop(); } catch {} }
    try { engine.shutdown(); } catch {}
  }

  private fail(message: string): void {
    this.generation++;
    this.state = 'error';
    this.startedAudio = false;
    this.release(true);
    this.emit(message);
  }

  private complete(message: string): void {
    this.state = 'complete';
    this.startedAudio = false;
    this.release(false);
    this.emit(message);
  }

  private static interruptOthers(keep: LexiNoteSpeech): void {
    const sessions = Array.from(LexiNoteSpeech.sessions);
    for (const session of sessions) {
      if (session !== keep && session.active()) { session.stop(); }
    }
  }

  /** Splits text at paragraph and sentence boundaries while keeping each request small. */
  static chunksOf(text: string): string[] {
    const normalized = text.replace(/\r\n?/g, '\n').replace(/[ \t]+/g, ' ').replace(/\n{3,}/g, '\n\n').trim();
    if (!normalized) { return []; }
    const chunks: string[] = [];
    for (const paragraph of normalized.split(/\n+/)) {
      const units: string[] = [];
      const sentencePattern = /[^。！？!?；;]+[。！？!?；;]?/g;
      let match: RegExpExecArray | null = sentencePattern.exec(paragraph);
      while (match) {
        const unit = match[0].trim();
        if (unit.length > 0) { units.push(unit); }
        match = sentencePattern.exec(paragraph);
      }
      let current = '';
      for (const unit of units) {
        if (unit.length > LexiNoteSpeech.CHUNK_LIMIT) {
          if (current) { chunks.push(current); current = ''; }
          for (let start = 0; start < unit.length; start += LexiNoteSpeech.CHUNK_LIMIT) {
            chunks.push(unit.substring(start, start + LexiNoteSpeech.CHUNK_LIMIT));
          }
          continue;
        }
        if (current && current.length + unit.length + 1 > LexiNoteSpeech.CHUNK_LIMIT) {
          chunks.push(current);
          current = unit;
        } else {
          current = current ? `${current}${/[。！？!?；;]$/.test(current) ? '' : ' '}${unit}` : unit;
        }
      }
      if (current) { chunks.push(current); }
    }
    return chunks;
  }

  async start(text: string, listener: (snapshot: LexiReadAloudSnapshot) => void): Promise<void> {
    if (this.disposed || this.active()) { return; }
    LexiNoteSpeech.interruptOthers(this);
    this.listener = listener;
    this.chunks = LexiNoteSpeech.chunksOf(text);
    this.index = 0;
    this.startedAudio = false;
    this.state = 'starting';
    if (this.chunks.length === 0) {
      this.state = 'error';
      this.emit('这篇笔记还没有可朗读的文字。');
      return;
    }
    if (!LexiNoteSpeech.supported()) {
      this.state = 'error';
      this.emit('这台设备未提供离线朗读，可继续阅读文字。');
      return;
    }
    const generation = ++this.generation;
    // SpeakParams.requestId only permits letters, digits and Chinese characters.
    const token = util.generateRandomUUID(true).replace(/[^A-Za-z0-9]/g, '');
    this.sessionId = `lexiread${token || String(generation)}`;
    LexiNoteSpeech.sessions.add(this);
    this.emit('正在准备中文离线朗读…');
    this.readyTimer = setTimeout((): void => {
      if (this.current(generation) && !this.startedAudio) {
        this.fail('离线朗读启动超时，请稍后重试。');
      }
    }, 12000);
    try {
      const params: textToSpeech.CreateEngineParams = {
        language: 'zh-CN',
        person: 13,
        online: 1,
        extraParams: { style: 'interaction-broadcast', locate: 'CN', isBackStage: false }
      };
      const engine = await textToSpeech.createEngine(params);
      if (!this.current(generation)) {
        try { engine.shutdown(); } catch {}
        return;
      }
      this.engine = engine;
      const recognitionListener: textToSpeech.SpeakListener = {
        onStart: (requestId: string, _response: textToSpeech.StartResponse): void => {
          if (!this.current(generation) || this.state !== 'speaking' || requestId !== this.currentRequestId()) {
            return;
          }
          this.startedAudio = true;
          this.clearReadyTimer();
          this.emit(`正在朗读第 ${this.index + 1} 段，共 ${this.chunks.length} 段。`);
        },
        onComplete: (requestId: string, response: textToSpeech.CompleteResponse): void => {
          if (!this.current(generation) || requestId !== this.currentRequestId()) { return; }
          // CompleteResponse.type: 0 = synthesis complete (playback still running), 1 = playback complete.
          if (response && typeof response.type === 'number' && response.type !== 1) { return; }
          this.startedAudio = true;
          this.clearReadyTimer();
          this.index++;
          if (this.index < this.chunks.length && this.state === 'speaking') {
            this.speakCurrent(generation);
          } else if (this.index >= this.chunks.length) {
            this.complete('朗读完成。');
          }
        },
        onStop: (requestId: string, _response: textToSpeech.StopResponse): void => {
          if (!this.current(generation) || (requestId && !requestId.startsWith(this.sessionId))) { return; }
          this.complete('朗读已停止。');
        },
        onError: (requestId: string, errorCode: number, _errorMessage: string): void => {
          if (!this.current(generation) || (requestId && !requestId.startsWith(this.sessionId))) { return; }
          this.fail(`离线朗读暂不可用（${errorCode}）。可稍后重试或继续阅读文字。`);
        }
      };
      engine.setListener(recognitionListener);
      this.state = 'speaking';
      this.speakCurrent(generation);
    } catch {
      if (this.current(generation)) {
        this.fail('无法启动设备的中文离线朗读。未尝试联网合成，可继续阅读文字。');
      }
    }
  }

  private speakCurrent(generation: number): void {
    if (!this.current(generation) || !this.engine || this.index >= this.chunks.length) { return; }
    const requestId = this.currentRequestId();
    const params: textToSpeech.SpeakParams = {
      requestId,
      extraParams: { style: 'interaction-broadcast', locate: 'CN', isBackStage: false }
    };
    try {
      this.engine.speak(this.chunks[this.index], params);
      this.emit(`正在朗读第 ${this.index + 1} 段，共 ${this.chunks.length} 段。`);
    } catch {
      this.fail('朗读请求未能发送，已停止本次朗读。');
    }
  }

  stop(): void {
    if (!this.active()) { return; }
    this.generation++;
    this.state = 'stopped';
    this.startedAudio = false;
    this.release(true);
    this.emit('朗读已停止。');
  }

  static onWindowForeground(windowKey: string): void {
    if (windowKey) { LexiNoteSpeech.foregroundWindows.add(windowKey); }
  }

  static onWindowBackground(windowKey: string): void {
    if (windowKey) { LexiNoteSpeech.foregroundWindows.delete(windowKey); }
    if (LexiNoteSpeech.foregroundWindows.size === 0) {
      LexiNoteSpeech.handleBackground();
    }
  }

  /** Stops active speech cleanly when the app moves to the background. */
  static handleBackground(): void {
    LexiNoteSpeech.interruptAll();
  }

  static interruptAll(): void {
    const sessions = Array.from(LexiNoteSpeech.sessions);
    for (const session of sessions) {
      if (session.active()) { session.stop(); }
    }
  }

  dispose(): void {
    if (this.disposed) { return; }
    this.disposed = true;
    this.generation++;
    this.state = 'stopped';
    this.startedAudio = false;
    this.release(true);
    this.listener = (_snapshot: LexiReadAloudSnapshot): void => {};
  }
}
