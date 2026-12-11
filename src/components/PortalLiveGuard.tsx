import { useEffect, useState, type ReactNode } from 'react';

// The live class room carries a child's lesson and their face, so it is wrapped in this
// guard for the whole time it is open. Three things happen at once:
//
//  1. The shortcuts that copy the screen — PrintScreen, Ctrl/Cmd + P, Ctrl/Cmd + S and the
//     macOS capture combinations — and the right-click and drag menus are held back.
//  2. The picture is covered the moment the window loses focus, which is what happens when
//     a screen recorder or a screenshot tool takes over the desktop.
//  3. A faint diagonal stamp of the student's own name and class drifts across the room, so
//     a photograph of the screen still says whose account it came from.
//
// No browser can stop an operating system from capturing the screen, so this raises the cost
// of a leak and makes the copy traceable rather than pretending to make it impossible.
export function PortalLiveGuard({ name, detail, children }: { name: string; detail: string; children: ReactNode }) {
  const [covered, setCovered] = useState(false);
  const [drift, setDrift] = useState(0);

  useEffect(() => {
    const onKeyDown = (event: KeyboardEvent) => {
      const key = event.key.toLowerCase();
      const mod = event.ctrlKey || event.metaKey;

      // The print and save dialogs, and the Windows / Linux screen-capture key.
      if (key === 'printscreen') { event.preventDefault(); return; }
      if (mod && (key === 'p' || key === 's')) { event.preventDefault(); return; }
      // The macOS capture family: Cmd + Shift + 3, 4, 5 and 6, and Cmd + Shift + S.
      if (event.metaKey && event.shiftKey && ['3', '4', '5', '6', 's'].includes(key)) {
        event.preventDefault();
        return;
      }
      // Windows / Linux: Ctrl + Shift + S (snipping) and Ctrl + Shift + PrintScreen.
      if (event.ctrlKey && event.shiftKey && (key === 's' || key === 'printscreen')) {
        event.preventDefault();
      }
    };

    const block = (event: Event) => event.preventDefault();
    const cover = () => setCovered(true);
    const uncover = () => setCovered(false);
    const onVisibility = () => setCovered(document.hidden);

    window.addEventListener('keydown', onKeyDown, true);
    document.addEventListener('contextmenu', block);
    document.addEventListener('dragstart', block);
    window.addEventListener('blur', cover);
    window.addEventListener('focus', uncover);
    document.addEventListener('visibilitychange', onVisibility);

    return () => {
      window.removeEventListener('keydown', onKeyDown, true);
      document.removeEventListener('contextmenu', block);
      document.removeEventListener('dragstart', block);
      window.removeEventListener('blur', cover);
      window.removeEventListener('focus', uncover);
      document.removeEventListener('visibilitychange', onVisibility);
    };
  }, []);

  // The watermark walks across the room in steps, so a single still frame never lines the
  // stamp up the same way twice.
  useEffect(() => {
    const timer = window.setInterval(() => setDrift((value) => (value + 1) % 4), 4000);
    return () => window.clearInterval(timer);
  }, []);

  const stamp = `${name} · ${detail}`;

  return (
    <div className={`portal-live-guard${covered ? ' covered' : ''}`}>
      <div className="portal-live-guard-body" aria-hidden={covered}>{children}</div>

      <div className={`portal-live-watermark drift-${drift}`} aria-hidden="true">
        {Array.from({ length: 16 }).map((_, index) => <span key={index}>{stamp}</span>)}
      </div>

      {covered && (
        <div className="portal-live-cover">
          <div className="portal-live-cover-card">
            <strong>Live class hidden</strong>
            <p>
              The room is covered while this window is not in front, so it cannot be captured.
              Come back to this tab to carry on watching.
            </p>
          </div>
        </div>
      )}
    </div>
  );
}
