// Timeline player: owns the current step index and the play/pause timer.
// DOM-free; the scheduler is injectable so it can be tested deterministically.

export const defaultScheduler = {
  set: (fn, ms) => setTimeout(fn, ms),
  clear: (h) => clearTimeout(h),
};

export const MIN_SPEED = 0.25;
export const MAX_SPEED = 30;

export class Player {
  /**
   * @param {{onChange?: (index:number, player:Player) => void, scheduler?: {set: Function, clear: Function}, speed?: number}} opts
   * speed is in steps per second.
   */
  constructor({ onChange = () => {}, scheduler = defaultScheduler, speed = 2 } = {}) {
    this.onChange = onChange;
    this.scheduler = scheduler;
    this.speed = speed;
    this.length = 0;
    this.index = 0;
    this.playing = false;
    this.timer = null;
  }

  load(length, index = 0) {
    this.pause();
    this.length = Math.max(0, length | 0);
    this.index = Math.min(Math.max(0, index | 0), Math.max(0, this.length - 1));
    this.emit();
  }

  get atEnd() {
    return this.index >= this.length - 1;
  }

  emit() {
    this.onChange(this.index, this);
  }

  seek(i) {
    if (this.length === 0) return;
    const j = Math.min(Math.max(0, Math.round(i)), this.length - 1);
    if (j !== this.index) {
      this.index = j;
      this.emit();
    }
  }

  next() {
    this.seek(this.index + 1);
  }

  prev() {
    this.seek(this.index - 1);
  }

  first() {
    this.seek(0);
  }

  last() {
    this.seek(this.length - 1);
  }

  setSpeed(stepsPerSecond) {
    const s = Number(stepsPerSecond);
    this.speed = Math.min(MAX_SPEED, Math.max(MIN_SPEED, Number.isFinite(s) ? s : 2));
    if (this.playing) {
      this.scheduler.clear(this.timer);
      this.schedule();
    }
  }

  get interval() {
    return 1000 / this.speed;
  }

  schedule() {
    this.timer = this.scheduler.set(() => this.tick(), this.interval);
  }

  tick() {
    this.timer = null;
    if (!this.playing) return;
    if (this.atEnd) {
      this.pause();
      return;
    }
    this.index++;
    this.emit();
    if (this.atEnd) this.pause();
    else this.schedule();
  }

  play() {
    if (this.playing || this.length <= 1) return;
    if (this.atEnd) {
      this.index = 0;
      this.emit();
    }
    this.playing = true;
    this.emit();
    this.schedule();
  }

  pause() {
    if (this.timer !== null) this.scheduler.clear(this.timer);
    this.timer = null;
    if (this.playing) {
      this.playing = false;
      this.emit();
    }
  }

  toggle() {
    if (this.playing) this.pause();
    else this.play();
  }
}
