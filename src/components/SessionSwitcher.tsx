import { useState, useRef, useEffect, type FormEvent } from 'react';
import { Calendar, Check, ChevronDown, Plus, X } from 'lucide-react';
import { useSession } from '@/lib/sessionContext';
import { useAuth } from '@/lib/auth';

export function SessionSwitcher() {
  const { sessions, selectedSession, selectedSessionId, selectSession, addSession, loading } = useSession();
  const { profile } = useAuth();
  const isAdmin = profile?.role === 'admin';
  const [open, setOpen] = useState(false);
  const [showNew, setShowNew] = useState(false);
  const [newName, setNewName] = useState('');
  const [newStart, setNewStart] = useState('');
  const [newEnd, setNewEnd] = useState('');
  const [busy, setBusy] = useState(false);
  const ref = useRef<HTMLDivElement>(null);

  useEffect(() => {
    const handler = (e: MouseEvent) => {
      if (ref.current && !ref.current.contains(e.target as Node)) { setOpen(false); setShowNew(false); }
    };
    document.addEventListener('mousedown', handler);
    return () => document.removeEventListener('mousedown', handler);
  }, []);

  if (loading || sessions.length === 0) return null;

  const submitNew = async (e: FormEvent) => {
    e.preventDefault();
    if (!newName.trim()) return;
    setBusy(true);
    const error = await addSession({ session_name: newName.trim(), start_date: newStart || null, end_date: newEnd || null });
    setBusy(false);
    if (error) return;
    setNewName(''); setNewStart(''); setNewEnd(''); setShowNew(false);
  };

  return (
    <div className="session-switcher" ref={ref}>
      <button
        className="session-switcher-btn"
        onClick={() => setOpen((v) => !v)}
        title="Switch academic session"
      >
        <Calendar size={15} />
        <span>{selectedSession?.session_name ?? 'Select session'}</span>
        <ChevronDown size={14} />
      </button>

      {open && (
        <div className="session-switcher-menu">
          <div className="session-switcher-list">
            {sessions.map((s) => (
              <button
                key={s.id}
                className={`session-switcher-item${s.id === selectedSessionId ? ' active' : ''}`}
                onClick={() => { selectSession(s.id); setOpen(false); }}
              >
                <span>{s.session_name}</span>
                {s.is_current && <small className="session-current-tag">Current</small>}
                {s.id === selectedSessionId && <Check size={14} />}
              </button>
            ))}
          </div>

          {isAdmin && (
            <>
              <div className="session-switcher-divider" />
              {showNew ? (
                <form className="session-switcher-new" onSubmit={submitNew}>
                  <div className="session-switcher-new-head">
                    <span>New session</span>
                    <button type="button" onClick={() => setShowNew(false)}><X size={14} /></button>
                  </div>
                  <input
                    value={newName}
                    onChange={(e) => setNewName(e.target.value)}
                    placeholder="e.g. 2027-2028"
                    autoFocus
                    required
                  />
                  <div className="session-switcher-dates">
                    <input type="date" value={newStart} onChange={(e) => setNewStart(e.target.value)} title="Start date" />
                    <input type="date" value={newEnd} onChange={(e) => setNewEnd(e.target.value)} title="End date" />
                  </div>
                  <button type="submit" className="primary-button session-switcher-add" disabled={busy}>
                    <Plus size={14} /> Add session
                  </button>
                </form>
              ) : (
                <button className="session-switcher-new-btn" onClick={() => setShowNew(true)}>
                  <Plus size={14} /> New session
                </button>
              )}
            </>
          )}
        </div>
      )}
    </div>
  );
}
