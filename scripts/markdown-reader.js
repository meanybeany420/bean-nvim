// One frame-driven scroll target avoids restarting native smooth-scroll on repeats.
(() => {
  const reducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)');
  const scrollKeys = {j: 1, k: -1, d: 2.5, u: -2.5};
  let lastG = null;
  let held = null, heldSince = 0, frame = null, previous = 0, target = window.scrollY;
  let position = window.scrollY;

  const stop = () => {
    if (frame !== null) cancelAnimationFrame(frame);
    frame = null;
    held = null;
    target = window.scrollY;
    position = window.scrollY;
  };
  const animate = (now) => {
    frame = null;
    // Clamp time after stalls rather than lurching forward on a delayed frame.
    const dt = Math.min(40, Math.max(0, now - previous));
    previous = now;
    if (held && now - heldSince > 180) {
      // A little stronger, but bounded: at most 50% above base speed.
      const acceleration = Math.min(1.5, Math.exp((now - heldSince) * 0.00014));
      target += scrollKeys[held] * 400 * acceleration * dt / 1000;
    }
    target = Math.max(0, Math.min(target, document.documentElement.scrollHeight - window.innerHeight));
    const distance = target - position;
    // Accumulate subpixel movement instead of losing it to scrollY rounding.
    position = Math.abs(distance) < 0.5 ? target : position + distance * (1 - Math.exp(-dt / 55));
    window.scrollTo({top: position, behavior: 'instant'});
    if (held || Math.abs(target - position) > 0.5) frame = requestAnimationFrame(animate);
  };

  document.addEventListener('keydown', (event) => {
    const element = event.target instanceof Element ? event.target : document.body;
    if (event.defaultPrevented || event.isComposing || event.ctrlKey || event.altKey || event.metaKey ||
        element.isContentEditable || element.closest('input, textarea, select, [role="textbox"]')) {
      lastG = null;
      stop();
      return;
    }
    const now = performance.now();
    if (event.key === 'g' && !event.repeat) {
      event.preventDefault();
      stop();
      if (lastG !== null && now - lastG < 1000) {
        window.scrollTo({top: 0, behavior: 'instant'});
        lastG = null;
      } else {
        lastG = now;
      }
      return;
    }
    lastG = null;
    if (Object.hasOwn(scrollKeys, event.key)) {
      event.preventDefault();
      if (reducedMotion.matches) {
        stop();
        window.scrollBy({top: scrollKeys[event.key] * 60, behavior: 'instant'});
      } else if (held !== event.key) {
        stop();
        held = event.key;
        heldSince = previous = now;
        target = window.scrollY + scrollKeys[held] * 60;
        frame = requestAnimationFrame(animate);
      }
    } else if (event.key === 'G') {
      event.preventDefault();
      stop();
      window.scrollTo({top: document.documentElement.scrollHeight, behavior: 'instant'});
    }
  });
  document.addEventListener('keyup', (event) => {
    if (event.key === held) held = null;
  });
  // Let wheel/touch/selection and window switching take over without fighting them.
  document.addEventListener('wheel', stop, {passive: true});
  document.addEventListener('pointerdown', stop, {passive: true});
  document.addEventListener('touchstart', stop, {passive: true});
  window.addEventListener('blur', () => {lastG = null; stop();});
  document.addEventListener('visibilitychange', () => {if (document.hidden) {lastG = null; stop();}});
  reducedMotion.addEventListener('change', stop);
})();
