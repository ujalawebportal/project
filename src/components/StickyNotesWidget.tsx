import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { AlarmClock, Bell, Check, Plus, StickyNote as StickyIcon, Trash2, X } from 'lucide-react';
import {
  createStickyNote, deleteStickyNote, fetchStickyNotes, updateStickyNote,
  STICKY_COLORS, type StickyNote, type StickyNoteColor,
} from '@/lib/stickyNotes';
import { useAuth } from '@/lib/auth';

// ─────────────────────────────────────────────────────────────────────────────
// Web Audio chime — no external audio file needed.
// A short two-tone bell synthesized with an oscillator and an exponential decay.
// ─────────────────────────────────────────────────────────────────────────────
function playChime() {
  try {
    const AudioCtx = window.AudioContext || (window as unknown as { webkitAudioContext: typeof AudioContext }).webkitAudioContext;
    const ctx = new AudioCtx();
    const now = ctx.currentTime;

    const playTone = (freq: number, start: number, duration: number) => {
      const osc = ctx.createOscillator();
      const gain = ctx.createGain();
      osc.type = 'sine';
      osc.frequency.value = freq;
      gain.gain.setValueAtTime(0, now + start);
      gain.gain.linearRampToValueAtTime(0.3, now + start + 0.02);
      gain.gain.exponentialRampToValueAtTime(0.001, now + start + duration);
      osc.connect(gain);
      gain.connect(ctx.destination);
      osc.start(now + start);
      osc.stop(now + start + duration);
    };

    playTone(880, 0, 0.5);
    playTone(1320, 0.15, 0.6);

    setTimeout(() => { try { ctx.close(); } catch { /* already closed */ } }, 2000);
  } catch {
    // AudioContext not available (older browser) — silently skip
  }
}

const COLOR_MAP = new Map<StickyNoteColor, { ring: string; bg: string }>(
  STICKY_COLORS.map((c) => [c.value, { ring: c.ring, bg: c.bg }]),
);

const colorStyle = (color: StickyNoteColor) => COLOR_MAP.get(color) ?? COLOR_MAP.get('yellow')!;

function formatAlarm(ts: string | null): string {
  if (!ts) return '';
  const d = new Date(ts);
  return d.toLocaleString(undefined, { month: 'short', day: 'numeric', hour: '2-digit', minute: '2-digit' });
}

function isAlarmDue(note: StickyNote): boolean {
  if (!note.alarm_at || note.is_done) return false;
  const effective = note.snoozed_until ?? note.alarm_at;
  return new Date(effective).getTime() <= Date.now();
}

// ─────────────────────────────────────────────────────────────────────────────
// Main widget — shown on staff dashboards (admin, accountant, office_assistant, teacher).
// ─────────────────────────────────────────────────────────────────────────────
export function StickyNotesWidget({ onToast }: { onToast: (message: string) => void }) {
  const { profile } = useAuth();
  const [notes, setNotes] = useState<StickyNote[]>([]);
  const [loading, setLoading] = useState(true);
  const [adding, setAdding] = useState(false);
  const [content, setContent] = useState('');
  const [color, setColor] = useState<StickyNoteColor>('yellow');
  const [alarmAt, setAlarmAt] = useState('');
  const [alarmedNote, setAlarmedNote] = useState<StickyNote | null>(null);
  const lastAlarmIdRef = useRef<string | null>(null);

  const load = useCallback(async () => {
    const result = await fetchStickyNotes();
    setNotes(result.notes);
    setLoading(false);
  }, []);

  useEffect(() => { void load(); }, [load]);

  // Alarm watcher: every 10s, check if any note's alarm has arrived.
  useEffect(() => {
    const check = () => {
      const due = notes.find((n) => isAlarmDue(n));
      if (due && lastAlarmIdRef.current !== due.id) {
        lastAlarmIdRef.current = due.id;
        setAlarmedNote(due);
        playChime();
      }
    };
    check();
    const interval = window.setInterval(check, 10000);
    return () => window.clearInterval(interval);
  }, [notes]);

  const addNote = async () => {
    if (!content.trim()) { onToast('Write something first.'); return; }
    const alarm = alarmAt ? new Date(alarmAt).toISOString() : null;
    const result = await createStickyNote({ content: content.trim(), color, alarm_at: alarm });
    if (result.error) { onToast(result.error); return; }
    setContent('');
    setAlarmAt('');
    setColor('yellow');
    setAdding(false);
    onToast('Note added.');
    await load();
  };

  const toggleDone = async (note: StickyNote) => {
    const err = await updateStickyNote(note.id, { is_done: !note.is_done });
    if (err) { onToast(err); return; }
    await load();
  };

  const removeNote = async (note: StickyNote) => {
    const err = await deleteStickyNote(note.id);
    if (err) { onToast(err); return; }
    onToast('Note deleted.');
    await load();
  };

  const snoozeAlarm = async (minutes: number) => {
    if (!alarmedNote) return;
    const snoozed = new Date(Date.now() + minutes * 60_000).toISOString();
    await updateStickyNote(alarmedNote.id, { snoozed_until: snoozed });
    onToast(`Snoozed for ${minutes} minute${minutes === 1 ? '' : 's'}.`);
    setAlarmedNote(null);
    lastAlarmIdRef.current = null;
    await load();
  };

  const dismissAlarm = () => {
    setAlarmedNote(null);
    lastAlarmIdRef.current = null;
  };

  const pending = notes.filter((n) => !n.is_done);
  const done = notes.filter((n) => n.is_done);

  if (loading) return null;

  return (
    <>
      <section className="sticky-notes-widget">
        <div className="sticky-notes-head">
          <div className="sticky-notes-title">
            <StickyIcon size={18} />
            <h3>My Sticky Notes</h3>
            {pending.length > 0 && <span className="sticky-count">{pending.length}</span>}
          </div>
          <button className="secondary-button sticky-add-btn" onClick={() => setAdding((v) => !v)}>
            <Plus size={15} /> {adding ? 'Cancel' : 'Add Note'}
          </button>
        </div>

        {adding && (
          <div className="sticky-note-form">
            <textarea
              autoFocus
              rows={2}
              value={content}
              onChange={(e) => setContent(e.target.value)}
              placeholder="Write your reminder…"
              maxLength={500}
            />
            <div className="sticky-note-form-row">
              <div className="sticky-color-picker">
                {STICKY_COLORS.map((c) => (
                  <button
                    key={c.value}
                    type="button"
                    className={`sticky-color-dot ${color === c.value ? 'selected' : ''}`}
                    style={{ background: c.ring }}
                    onClick={() => setColor(c.value)}
                    aria-label={c.label}
                  />
                ))}
              </div>
              <label className="sticky-alarm-field">
                <AlarmClock size={14} />
                <input
                  type="datetime-local"
                  value={alarmAt}
                  onChange={(e) => setAlarmAt(e.target.value)}
                />
              </label>
              <button className="primary-button" onClick={() => void addNote()}>
                <Check size={15} /> Save
              </button>
            </div>
          </div>
        )}

        {pending.length === 0 && done.length === 0 ? (
          <p className="sticky-empty">No notes yet. Click "Add Note" to create one.</p>
        ) : (
          <div className="sticky-notes-grid">
            {pending.map((note) => {
              const cs = colorStyle(note.color);
              const due = isAlarmDue(note);
              return (
                <div
                  key={note.id}
                  className={`sticky-note-card ${due ? 'alarm-due' : ''}`}
                  style={{ borderLeftColor: cs.ring, background: cs.bg }}
                >
                  {note.alarm_at && (
                    <span className={`sticky-alarm-tag ${due ? 'due' : ''}`}>
                      <Bell size={11} /> {formatAlarm(note.snoozed_until ?? note.alarm_at)}
                    </span>
                  )}
                  <p className="sticky-note-content">{note.content}</p>
                  <div className="sticky-note-actions">
                    <button className="fee-link" onClick={() => void toggleDone(note)} title="Mark done">
                      <Check size={13} /> Done
                    </button>
                    <button className="fee-link danger" onClick={() => void removeNote(note)} title="Delete">
                      <Trash2 size={13} />
                    </button>
                  </div>
                </div>
              );
            })}
            {done.map((note) => {
              const cs = colorStyle(note.color);
              return (
                <div
                  key={note.id}
                  className="sticky-note-card done"
                  style={{ borderLeftColor: cs.ring, background: cs.bg, opacity: 0.6 }}
                >
                  <p className="sticky-note-content" style={{ textDecoration: 'line-through' }}>{note.content}</p>
                  <div className="sticky-note-actions">
                    <button className="fee-link" onClick={() => void toggleDone(note)} title="Undo">
                      <Check size={13} /> Undo
                    </button>
                    <button className="fee-link danger" onClick={() => void removeNote(note)} title="Delete">
                      <Trash2 size={13} />
                    </button>
                  </div>
                </div>
              );
            })}
          </div>
        )}
      </section>

      {alarmedNote && (
        <div className="notice-overlay sticky-alarm-overlay" onClick={(e) => e.stopPropagation()}>
          <section className="notice-modal sticky-alarm-modal">
            <div className="sticky-alarm-header">
              <div className="sticky-alarm-icon">
                <AlarmClock size={28} />
              </div>
              <button className="close-button" onClick={dismissAlarm} aria-label="Dismiss"><X size={18} /></button>
            </div>
            <h2>Reminder Alert</h2>
            <p className="sticky-alarm-body">{alarmedNote.content}</p>
            {alarmedNote.alarm_at && (
              <span className="sticky-alarm-time">Set for {formatAlarm(alarmedNote.snoozed_until ?? alarmedNote.alarm_at)}</span>
            )}
            <div className="sticky-alarm-actions">
              <button className="secondary-button" onClick={() => void snoozeAlarm(5)}>
                <AlarmClock size={16} /> Snooze 5 min
              </button>
              <button className="primary-button" onClick={dismissAlarm}>
                <Check size={16} /> Dismiss
              </button>
            </div>
          </section>
        </div>
      )}
    </>
  );
}

// Unused import guard — Bell is used in the alarm tag
void Bell;
