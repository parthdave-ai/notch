import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { runInNewContext } from 'node:vm';

// Drive the page's real animation scheduler through its browser events with no display
// or timers. The segment scripts use this same public Kit interface.
function page() {
  const document = Object.assign(new EventTarget(), {
    hidden: false,
    querySelector: () => null,
    querySelectorAll: () => [],
    documentElement: { classList: { toggle() {}, add() {} } },
  });
  const events = new EventTarget();
  const frames = [];
  const window = { document, innerHeight: 800, innerWidth: 1440 };
  runInNewContext(readFileSync(new URL('../Website/app.js', import.meta.url), 'utf8'), {
    document, window, console,
    navigator: { platform: 'Mac', language: 'en-CA' },
    matchMedia: () => ({ matches: false, addEventListener() {} }),
    addEventListener: events.addEventListener.bind(events),
    requestAnimationFrame(callback) { frames.push(callback); return frames.length; },
  });
  const flush = () => frames.splice(0).forEach(callback => callback());
  const hide = hidden => {
    document.hidden = hidden;
    document.dispatchEvent(new Event('visibilitychange'));
    flush();
  };
  return { kit: window.Kit, hide, flush };
}

test('hidden tabs suspend autoplay and resume the visible scene only when motion is enabled', () => {
  const { kit, hide, flush } = page();
  const makeScene = top => {
    const root = {
      closest: () => null,
      getBoundingClientRect: () => ({ top, bottom: top + 300, height: 300, width: 400, left: 0 }),
    };
    const scene = {
      active: false, starts: 0,
      start() { this.active = true; this.starts++; },
      stop() { this.active = false; },
    };
    kit.whenVisible(root, scene);
    return scene;
  };
  const visible = makeScene(300);
  const offscreen = makeScene(1200);
  flush();
  assert.equal(visible.active, true);
  assert.equal(offscreen.active, false);
  hide(true);
  assert.equal(kit.turns.playing.length, 0);
  visible.start();
  kit.turns.hold(visible);
  kit.turns.release(visible);
  flush();
  assert.equal(visible.starts, 1);
  kit.motion.set(false);
  hide(false);
  assert.equal(kit.turns.playing.length, 0);
  kit.motion.set(true);
  flush();
  assert.equal(visible.starts, 2);
  assert.equal(offscreen.starts, 0);
  hide(true);
  hide(false);
  assert.equal(visible.starts, 3);
});
