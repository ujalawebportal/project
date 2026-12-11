import { useEffect, useRef, useState } from 'react';
import { Bell, X } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { useAuth } from '@/lib/auth';

type NotificationRow = {
  id: string;
  title: string;
  body: string;
  attendance_date: string | null;
  created_at: string;
};

// The top-bar bell opens a small panel with the newest portal notices. The query is
// the same table the portal screens already read, filtered to what this account may
// see — a family only ever receives rows about their own children.
export function NotificationBell({ active }: { active: boolean }) {
  const { profile } = useAuth();
  const [open, setOpen] = useState(false);
  const [rows, setRows] = useState<NotificationRow[] | null>(null);
  const [error, setError] = useState<string | null>(null);
  const wrapRef = useRef<HTMLDivElement>(null);
  const bellRef = useRef<HTMLButtonElement>(null);
  const [panelPos, setPanelPos] = useState<{ top: number; right: number } | null>(null);

  const role = profile?.role ?? '';
  const isFamily = role === 'parent' || role === 'student' || role === 'student_parent';
  const isStaff = !isFamily;

  useEffect(() => {
    if (!open) return;
    let cancelled = false;
    void (async () => {
      setRows(null);
      setError(null);
      let query = supabase
        .from('school_portal_notifications')
        .select('id, title, body, attendance_date, created_at')
        .order('created_at', { ascending: false })
        .limit(12);
      if (!isStaff) {
        query = query.eq('notification_type', 'absence');
      }
      const { data, error: fetchError } = await query;
      if (cancelled) return;
      if (fetchError) {
        setError('Notifications could not be loaded right now.');
        setRows([]);
        return;
      }
      setRows((data ?? []) as NotificationRow[]);
    })();
    return () => { cancelled = true; };
  }, [open, isStaff]);

  useEffect(() => {
    if (!open) return;
    const onDocClick = (event: MouseEvent) => {
      if (wrapRef.current && !wrapRef.current.contains(event.target as Node)) setOpen(false);
    };
    document.addEventListener('mousedown', onDocClick);
    return () => document.removeEventListener('mousedown', onDocClick);
  }, [open]);

  // The panel is fixed to the viewport (not absolutely positioned inside the topbar)
  // so no parent scroll container, sidebar, or stacking context can ever clip it.
  useEffect(() => {
    if (!open) {
      setPanelPos(null);
      return;
    }
    const update = () => {
      const rect = bellRef.current?.getBoundingClientRect();
      if (!rect) return;
      setPanelPos({
        top: rect.bottom + 8,
        right: Math.max(8, window.innerWidth - rect.right),
      });
    };
    update();
    window.addEventListener('resize', update);
    return () => window.removeEventListener('resize', update);
  }, [open]);

  const dayLabel = (value: string | null) => {
    if (!value) return 'General notice';
    try {
      return new Date(`${value}T00:00:00`).toLocaleDateString(undefined, { weekday: 'short', day: 'numeric', month: 'short' });
    } catch {
      return value;
    }
  };

  return (
    <div className="notification-wrap" ref={wrapRef}>
      <button
        type="button"
        ref={bellRef}
        className={`icon-button notification${active ? ' has-activity' : ''}`}
        aria-label="Notifications"
        onClick={() => setOpen((current) => !current)}
      >
        <Bell size={19} />
        <i />
      </button>
      {open && (
        <div
          className="notification-panel"
          style={panelPos ? { top: panelPos.top, right: panelPos.right } : undefined}
          onClick={(event) => event.stopPropagation()}
        >
          <div className="notification-panel-head">
            <strong>Notifications</strong>
            <button type="button" className="close-button" onClick={() => setOpen(false)} aria-label="Close notifications"><X size={15} /></button>
          </div>
          {rows === null ? (
            <p className="notification-empty">Loading…</p>
          ) : error ? (
            <p className="notification-empty">{error}</p>
          ) : rows.length === 0 ? (
            <p className="notification-empty">No notifications yet. Attendance notices and school alerts will appear here.</p>
          ) : (
            <ul className="notification-list">
              {rows.map((row) => (
                <li key={row.id}>
                  <div>
                    <strong>{row.title || 'Notice'}</strong>
                    <span>{dayLabel(row.attendance_date)}</span>
                    {row.body && <p>{row.body}</p>}
                  </div>
                </li>
              ))}
            </ul>
          )}
        </div>
      )}
    </div>
  );
}
