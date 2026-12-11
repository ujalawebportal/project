import { useEffect, useState } from 'react';
import { EyeOff, ShieldAlert } from 'lucide-react';
import { useAuth } from '@/lib/auth';

// Content protection for the roles the school flagged: Office Assistant, Accountant and
// Teacher. While one of them is signed in the whole workspace is treated as confidential —
// selection, the context menu, copy / print / save shortcuts and screen-capture keys are
// blocked, the screen blurs behind a warning whenever the window loses focus (the moment a
// screenshot or capture tool would be used), and nothing sensitive is handed to the print
// stylesheet. The Administrator works unrestricted.

const PROTECTED_ROLES = ['office_assistant', 'accountant', 'teacher'];

export const isContentProtectedRole = (role: string | undefined) =>
  PROTECTED_ROLES.includes(role ?? '');

function keysMatch(event: KeyboardEvent): boolean {
  const key = event.key;
  const lower = key.toLowerCase();
  const meta = event.metaKey;
  const ctrl = event.ctrlKey;
  const shift = event.shiftKey;

  // PrintScreen (some browsers report it, some report the key as undefined but the code
  // as PrintScreen), and the Windows / macOS capture chords.
  if (key === 'PrintScreen' || event.code === 'PrintScreen') return true;
  if (meta && shift && ['3', '4', '5', 's'].includes(lower)) return true;      // Cmd+Shift+3/4/5, Cmd+Shift+S
  if (meta && shift && key === 'S') return true;                                // Win+Shift+S
  if (ctrl && ['p', 'c', 's', 'u'].includes(lower)) return true;               // print, copy, save, view-source
  if (meta && ['p', 'c', 's'].includes(lower)) return true;                     // macOS print / copy / save
  if (ctrl && shift && lower === 'i') return true;                              // devtools
  return false;
}

export function ContentProtectionGuard() {
  const { profile } = useAuth();
  const active = isContentProtectedRole(profile?.role);
  const [blurred, setBlurred] = useState(false);

  useEffect(() => {
    if (!active) return;

    const blockAndBlur = (event: Event) => { event.preventDefault(); setBlurred(true); };

    const onContextMenu = (event: MouseEvent) => event.preventDefault();
    const onSelectStart = (event: Event) => {
      const target = event.target as HTMLElement | null;
      // Allow typing inside form fields; block selecting everything else.
      if (target?.closest('input, textarea, select')) return;
      event.preventDefault();
    };
    const onCopy = (event: ClipboardEvent) => event.preventDefault();
    const onDrag = (event: DragEvent) => event.preventDefault();
    const onKeyDown = (event: KeyboardEvent) => {
      if (keysMatch(event)) {
        event.preventDefault();
        setBlurred(true);
        window.setTimeout(() => setBlurred(false), 2200);
      }
    };
    const onBlur = () => setBlurred(true);
    const onFocus = () => setBlurred(false);
    const onVisibility = () => setBlurred(document.visibilityState === 'hidden' || document.hidden ? true : blurred);

    document.body.classList.add('content-protected');
    document.addEventListener('contextmenu', onContextMenu);
    document.addEventListener('selectstart', onSelectStart);
    document.addEventListener('copy', onCopy);
    document.addEventListener('cut', onCopy);
    document.addEventListener('dragstart', onDrag);
    window.addEventListener('keydown', onKeyDown, true);
    window.addEventListener('blur', onBlur);
    window.addEventListener('focus', onFocus);
    document.addEventListener('visibilitychange', onVisibility);

    return () => {
      document.body.classList.remove('content-protected');
      document.removeEventListener('contextmenu', onContextMenu);
      document.removeEventListener('selectstart', onSelectStart);
      document.removeEventListener('copy', onCopy);
      document.removeEventListener('cut', onCopy);
      document.removeEventListener('dragstart', onDrag);
      window.removeEventListener('keydown', onKeyDown, true);
      window.removeEventListener('blur', onBlur);
      window.removeEventListener('focus', onFocus);
      document.removeEventListener('visibilitychange', onVisibility);
    };
    // `blurred` is intentionally omitted: the visibility handler only ever blurs.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [active]);

  // While a protected role is signed in, printing from the browser renders an empty page
  // with a notice, so nothing sensitive can be captured through the print dialog.
  useEffect(() => {
    if (!active) return;
    const style = document.createElement('style');
    style.textContent = '@media print { body > * { display: none !important; } body::after { content: "Printing is restricted for your role. Ask the administrator."; display: block; padding: 40px; font-size: 16px; } }';
    document.head.appendChild(style);
    return () => { style.remove(); };
  }, [active]);

  if (!active) return null;

  return (
    <>
      {blurred && (
        <div className="content-shield" role="alert">
          <ShieldAlert size={34} />
          <strong>Screenshot &amp; Screen Capture Restricted</strong>
          <span>Content is hidden while this window is not in focus.</span>
        </div>
      )}
      <span className="content-protected-badge" title="Content protection is active for your role">
        <EyeOff size={13} /> Protected
      </span>
    </>
  );
}
