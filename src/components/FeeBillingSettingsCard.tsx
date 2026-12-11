import { useEffect, useState, type FormEvent } from 'react';
import { CalendarClock, Save } from 'lucide-react';
import {
  DEFAULT_BILLING_SETTINGS, dueDateForMonth, fetchFeeBillingSettings, lateFineRuleText,
  saveFeeBillingSettings, type FeeBillingSettings, type LateFineMode,
} from '@/lib/feeBilling';
import { formatDay, formatMoney, monthKey, monthLabel } from '@/lib/fees';
import { Money } from '@/components/AmountPrivacy';

const MODE_OPTIONS: { value: LateFineMode; label: string }[] = [
  { value: 'fixed', label: 'Fixed amount' },
  { value: 'per_day', label: 'Per day' },
];

// The school-wide billing rule: the day of the month fees fall due, and what a fee that is
// still unpaid after that day costs. Only an administrator can change it, because it decides
// what every family in the school is charged.
export function FeeBillingSettingsCard({ isAdmin, onToast, onSaved }: {
  isAdmin: boolean;
  onToast: (message: string) => void;
  onSaved: () => void;
}) {
  const [settings, setSettings] = useState<FeeBillingSettings>(DEFAULT_BILLING_SETTINGS);
  const [draft, setDraft] = useState<FeeBillingSettings>(DEFAULT_BILLING_SETTINGS);
  const [loading, setLoading] = useState(true);
  const [saving, setSaving] = useState(false);

  useEffect(() => {
    let cancelled = false;
    void fetchFeeBillingSettings().then(({ settings: loaded }) => {
      if (cancelled) return;
      setSettings(loaded);
      setDraft(loaded);
      setLoading(false);
    });
    return () => { cancelled = true; };
  }, []);

  const set = <K extends keyof FeeBillingSettings>(key: K, value: FeeBillingSettings[K]) =>
    setDraft((current) => ({ ...current, [key]: value }));

  const setNumber = (key: keyof FeeBillingSettings, value: string) => {
    const parsed = Number(value);
    set(key, (Number.isFinite(parsed) && parsed >= 0 ? parsed : 0) as never);
  };

  const dirty = JSON.stringify(draft) !== JSON.stringify(settings);
  const month = monthKey();
  const previewDue = dueDateForMonth(month, draft.due_day);

  const save = async (event: FormEvent) => {
    event.preventDefault();
    setSaving(true);
    const error = await saveFeeBillingSettings(draft);
    setSaving(false);
    if (error) { onToast(error); return; }
    setSettings(draft);
    onToast(`Fee settings saved. Fees now fall due on day ${draft.due_day} of each month.`);
    onSaved();
  };

  const reset = () => setDraft(settings);

  return (
    <section className="fee-card fee-billing-card">
      <div className="fee-card-head">
        <div>
          <span className="eyebrow">Due date &amp; late fine</span>
          <h2>When fees fall due, and the fine after that</h2>
        </div>
        <span className="fee-hint"><CalendarClock size={14} /> Applies to every class</span>
      </div>

      {loading ? (
        <p className="fee-empty">Loading the fee settings…</p>
      ) : (
        <form className="fee-form" onSubmit={save}>
          <div className="fee-form-group">
            <p className="fee-form-group-label">Due date</p>
            <div className="fee-form-row">
              <label className="control-field"><span>Fee due day of the month</span>
                <input
                  type="number"
                  min="1"
                  max="28"
                  step="1"
                  value={draft.due_day}
                  onChange={(event) => setNumber('due_day', event.target.value)}
                  disabled={!isAdmin}
                />
                <small className="fee-sub">Between 1 and 28, so every month including February behaves the same.</small>
              </label>
              <div className="control-field fee-billing-preview">
                <span>Next due date</span>
                <strong>{previewDue ? formatDay(previewDue) : '—'}</strong>
                <small className="fee-sub">{monthLabel(month)} vouchers would be due on this day.</small>
              </div>
            </div>
          </div>

          <div className="fee-form-group">
            <p className="fee-form-group-label">Late fee fine</p>
            <div className="segmented-control fee-segmented">
              {MODE_OPTIONS.map((option) => (
                <button
                  key={option.value}
                  type="button"
                  className={draft.late_fine_mode === option.value ? 'selected' : ''}
                  onClick={() => set('late_fine_mode', option.value)}
                  disabled={!isAdmin}
                >
                  {option.label}
                </button>
              ))}
            </div>
            <div className="fee-form-row">
              <label className="control-field"><span>{draft.late_fine_mode === 'per_day' ? 'Fine per day (Rs)' : 'Fine amount (Rs)'}</span>
                <input
                  type="number"
                  min="0"
                  step="1"
                  value={draft.late_fine_amount}
                  onChange={(event) => setNumber('late_fine_amount', event.target.value)}
                  disabled={!isAdmin}
                  placeholder="0"
                />
                <small className="fee-sub">Set 0 for no late fine at all.</small>
              </label>
              <label className="control-field"><span>Grace days after the due date</span>
                <input
                  type="number"
                  min="0"
                  max="365"
                  step="1"
                  value={draft.late_fine_grace_days}
                  onChange={(event) => setNumber('late_fine_grace_days', event.target.value)}
                  disabled={!isAdmin}
                  placeholder="0"
                />
                <small className="fee-sub">Extra days before the fine starts, e.g. 3 gives families a little room.</small>
              </label>
              {draft.late_fine_mode === 'per_day' && (
                <label className="control-field"><span>Maximum fine (Rs)</span>
                  <input
                    type="number"
                    min="0"
                    step="1"
                    value={draft.late_fine_max}
                    onChange={(event) => setNumber('late_fine_max', event.target.value)}
                    disabled={!isAdmin}
                    placeholder="0"
                  />
                  <small className="fee-sub">The most a per-day fine can reach. Set 0 for no limit.</small>
                </label>
              )}
            </div>
          </div>

          <div className="fee-billing-summary">
            <span className="fee-billing-summary-icon"><CalendarClock size={16} /></span>
            <p>{lateFineRuleText(draft)}</p>
          </div>

          {isAdmin ? (
            <div className="fee-form-actions">
              <button type="submit" className="primary-button" disabled={saving || !dirty}>
                <Save size={16} /> {saving ? 'Saving…' : dirty ? 'Save fee settings' : 'Saved'}
              </button>
              {dirty && (
                <button type="button" className="secondary-button" onClick={reset} disabled={saving}>
                  Undo changes
                </button>
              )}
            </div>
          ) : (
            <p className="fee-note">Only an administrator can change the due date and the late fine.</p>
          )}
        </form>
      )}

      {!loading && settings.late_fine_amount > 0 && (
        <p className="fee-note">
          A fine is only ever added to a fee that is still unpaid. The counter screen shows the same fine, so what a
          family is told at the office matches the voucher. Current rule:{' '}
          <strong>{settings.late_fine_mode === 'per_day' ? `${formatMoney(settings.late_fine_amount)} per day` : `${formatMoney(settings.late_fine_amount)} once`}</strong>
          {settings.late_fine_grace_days > 0 ? ` after ${settings.late_fine_grace_days} day grace` : ''}.
        </p>
      )}
    </section>
  );
}
