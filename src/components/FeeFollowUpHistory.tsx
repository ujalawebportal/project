import { useEffect, useState } from 'react';
import {
  CalendarClock, Image as ImageIcon, Loader as Loader2, Mic, Phone, Trash2, User,
} from 'lucide-react';
import { useAuth } from '@/lib/auth';
import { formatMoney } from '@/lib/fees';
import {
  deleteFeeFollowUp, fetchFollowUpHistory, outcomeLabel,
  type FeeFollowUp,
} from '@/lib/feeFollowups';
import { ProofImageViewer } from '@/components/FeeFollowUpModal';
import type { Student } from '@/lib/schoolTypes';
import { Money } from '@/components/AmountPrivacy';

const stamp = (iso: string) =>
  new Date(iso).toLocaleString(undefined, { dateStyle: 'medium', timeStyle: 'short' });

// The complete call history for one student: every call, newest first, with the voice
// proof playable inline and the screenshot proof one click away.
export function FeeFollowUpHistory({ student, onClose, onToast, onChanged }: {
  student: Student;
  onClose: () => void;
  onToast: (message: string) => void;
  onChanged: () => Promise<void> | void;
}) {
  const { profile } = useAuth();
  const isAdmin = profile?.role === 'admin';
  const [entries, setEntries] = useState<FeeFollowUp[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [busyId, setBusyId] = useState('');
  const [shot, setShot] = useState<{ url: string; name: string } | null>(null);

  useEffect(() => {
    let cancelled = false;
    void (async () => {
      const result = await fetchFollowUpHistory(student.id);
      if (cancelled) return;
      setEntries(result.entries);
      setError(result.error);
      setLoading(false);
    })();
    return () => { cancelled = true; };
  }, [student.id]);

  const remove = async (entry: FeeFollowUp) => {
    setBusyId(entry.id);
    const result = await deleteFeeFollowUp(entry.id);
    setBusyId('');
    if (result.error) { onToast(result.error); return; }
    setEntries((current) => current.filter((item) => item.id !== entry.id));
    onToast('That follow-up was removed from the log.');
    await onChanged();
  };

  return (
    <div className="notice-overlay" onClick={onClose}>
      <section className="notice-modal fu-modal fu-history-modal" onClick={(event) => event.stopPropagation()}>
        <div className="notice-preview-top">
          <div>
            <span className="eyebrow">Call &amp; follow-up history</span>
            <h2 className="fu-modal-title">{student.full_name}</h2>
            <p className="fu-modal-sub">
              {student.class_name} · Section {student.section_name} ·{' '}
              <strong className="fu-due">{formatMoney(Math.max(0, Number(student.fee_balance ?? 0)))}</strong> outstanding
            </p>
          </div>
          <button className="close-button" onClick={onClose} aria-label="Close">×</button>
        </div>

        {error && <p className="dmc-warning">{error}</p>}

        {loading ? (
          <p className="empty-state"><Loader2 size={16} className="auth-spinner" /> Loading the call history…</p>
        ) : entries.length === 0 ? (
          <p className="empty-state">No call has been logged for this family yet. Use “Call &amp; Log Follow-Up” to record the first one.</p>
        ) : (
          <ol className="fu-timeline">
            {entries.map((entry) => (
              <li className="fu-entry" key={entry.id}>
                <span className={`fu-dot ${entry.outcome}`} />
                <div className="fu-entry-card">
                  <div className="fu-entry-head">
                    <strong>{outcomeLabel(entry.outcome)}</strong>
                    <span className="fu-entry-when"><CalendarClock size={12} /> {stamp(entry.logged_at)}</span>
                  </div>

                  <div className="fu-entry-facts">
                    <span><User size={12} /> {entry.logged_by_name || 'School staff'}</span>
                    <span><Phone size={12} /> Due at the call: {<Money value={formatMoney(Number(entry.due_amount ?? 0))} />}</span>
                    {entry.promised_date && (
                      <span className={entry.promised_date < new Date().toISOString().slice(0, 10) ? 'fu-late' : ''}>
                        <CalendarClock size={12} /> Promised: {new Date(`${entry.promised_date}T00:00:00`).toLocaleDateString(undefined, { dateStyle: 'medium' })}
                      </span>
                    )}
                  </div>

                  <p className="fu-entry-remarks">{entry.remarks}</p>

                  {(entry.voice_url || entry.screenshot_url) && (
                    <div className="fu-entry-proof">
                      {entry.voice_url && (
                        <div className="fu-audio">
                          <span className="fu-audio-label"><Mic size={13} /> {entry.voice_name || 'Voice proof'}</span>
                          <audio controls preload="none" src={entry.voice_url} />
                        </div>
                      )}
                      {entry.screenshot_url && (
                        <button
                          type="button"
                          className="fu-shot-thumb"
                          onClick={() => setShot({ url: entry.screenshot_url as string, name: entry.screenshot_name || 'Proof screenshot' })}
                        >
                          <img src={entry.screenshot_url} alt="Proof screenshot" />
                          <span><ImageIcon size={12} /> Open screenshot</span>
                        </button>
                      )}
                    </div>
                  )}

                  {isAdmin && (
                    <div className="fu-entry-actions">
                      <button type="button" className="live-mini danger" onClick={() => void remove(entry)} disabled={busyId === entry.id}>
                        <Trash2 size={13} /> Remove from log
                      </button>
                    </div>
                  )}
                </div>
              </li>
            ))}
          </ol>
        )}

        <div className="notice-preview-actions">
          <button className="secondary-button" onClick={onClose}>Close</button>
        </div>
      </section>

      {shot && <ProofImageViewer url={shot.url} name={shot.name} onClose={() => setShot(null)} />}
    </div>
  );
}
