import { useEffect, type ReactNode } from 'react';

// A screen the office counter may read but not carry away. The shortcuts that would copy
// the page — Ctrl/Cmd + P, Ctrl/Cmd + S, PrintScreen — and the right-click menu are held
// back, and the signed-in user's own name and post are laid across the panel in a faint
// diagonal, so a photograph of the screen still says who was looking at it.
export function ReadOnlyGuard({ name, role, children }: { name: string; role: string; children: ReactNode }) {
  useEffect(() => {
    const onKeyDown = (event: KeyboardEvent) => {
      const key = event.key.toLowerCase();
      if ((event.ctrlKey || event.metaKey) && (key === 'p' || key === 's')) {
        event.preventDefault();
        return;
      }
      if (key === 'printscreen') event.preventDefault();
    };
    const block = (event: Event) => event.preventDefault();
    window.addEventListener('keydown', onKeyDown);
    document.addEventListener('contextmenu', block);
    document.addEventListener('dragstart', block);
    return () => {
      window.removeEventListener('keydown', onKeyDown);
      document.removeEventListener('contextmenu', block);
      document.removeEventListener('dragstart', block);
    };
  }, []);

  const stamp = `${name} · ${role}`;

  return (
    <div className="read-only-guard">
      <div className="read-only-guard-body">{children}</div>
      <div className="read-only-watermark" aria-hidden="true">
        {Array.from({ length: 9 }).map((_, index) => <span key={index}>{stamp}</span>)}
      </div>
    </div>
  );
}
