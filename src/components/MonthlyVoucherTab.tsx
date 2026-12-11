import { useCallback, useEffect, useMemo, useState } from 'react';
import { CalendarClock, FileSpreadsheet, Printer, RefreshCw, Sparkles, TriangleAlert } from 'lucide-react';
import { ChallanView } from '@/components/FeeDocuments';
import {
  applyLateFeeFines, dueDateForMonth, fetchFeeBillingSettings, fetchMonthlyVoucherPreview,
  generateMonthlyVouchers, lateFineRuleText, monthlyRowHeads,
  type FeeBillingSettings, type LateFineResult, type MonthlyGenerationResult, type MonthlyVoucherPreview,
} from '@/lib/feeBilling';
import { formatDay, formatMoney, headsTotal, monthKey, monthLabel, monthOptions, type ChallanDocument, type PaymentSettings } from '@/lib/fees';
import { useClassOptions } from '@/lib/classSections';
import { Money } from '@/components/AmountPrivacy';

// One click for the whole month: a voucher for every active student, with the approved
// concession, the brother/sister discount and any carried-forward arrears already applied,
// and the late fine picked up automatically where the previous month is still unpaid.
//
// Nothing is written until the office has seen the run and pressed Generate, so a month can
// be looked at as many times as needed first.
export function MonthlyVoucherTab({ classList, sectionsFor, paymentSettings, onToast, onSaved }: {
  classList: string[];
  sectionsFor: (className: string) => string[];
  paymentSettings: PaymentSettings;
  onToast: (message: string) => void;
  onSaved: () => Promise<void> | void;
}) {
  const [month, setMonth] = useState(monthKey());
  const [classFilter, setClassFilter] = useState('');
  const [sectionFilter, setSectionFilter] = useState('');
  const [includeFines, setIncludeFines] = useState(true);
  const [settings, setSettings] = useState<FeeBillingSettings | null>(null);
  const [preview, setPreview] = useState<MonthlyVoucherPreview | null>(null);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState('');
  const [busy, setBusy] = useState<'generate' | 'fines' | ''>('');
  const [outcome, setOutcome] = useState<MonthlyGenerationResult | null>(null);
  const [fineOutcome, setFineOutcome] = useState<LateFineResult | null>(null);
  const [printable, setPrintable] = useState<ChallanDocument[]>([]);
  const fallbackClasses = useClassOptions();
  const classListOptions = classList.length ? classList : fallbackClasses;

  useEffect(() => {
    let cancelled = false;
    void fetchFeeBillingSettings().then(({ settings: loaded }) => {
      if (!cancelled) setSettings(loaded);
    });
    return () => { cancelled = true; };
  }, []);

  const load = useCallback(async () => {
    setLoading(true);
    const { preview: loaded, error: loadFailure } = await fetchMonthlyVoucherPreview(
      month,
      settings ? dueDateForMonth(month, settings.due_day) : null,
      classFilter || null,
      sectionFilter || null,
    );
    setLoading(false);
    if (loadFailure) { setError(loadFailure); setPreview(null); return; }
    setError('');
    setPreview(loaded);
  }, [month, classFilter, sectionFilter, settings]);

  useEffect(() => { void load(); }, [load]);

  // A new month or a new filter is a fresh run, so the previous outcome is cleared rather
  // than left on screen looking like it belongs to what is now shown.
  useEffect(() => { setOutcome(null); setFineOutcome(null); }, [month, classFilter, sectionFilter]);

  const rows = useMemo(() => preview?.rows ?? [], [preview]);
  const withStructure = rows.filter((row) => row.has_structure);
  const missingStructure = rows.filter((row) => !row.has_structure);
  const alreadyPaid = withStructure.filter((row) => row.existing_status === 'paid');
  const willRefresh = withStructure.filter((row) => row.existing && row.existing_status !== 'paid');
  const willCreate = withStructure.filter((row) => !row.existing);
  const arrearsRows = rows.filter((row) => row.arrears > 0);
  const fineRows = rows.filter((row) => row.late_fine > 0);
  const billedTotal = withStructure.reduce((total, row) => total + row.total, 0);
  const arrearsTotal = rows.reduce((total, row) => total + row.arrears, 0);
  const fineTotal = withStructure.reduce((total, row) => total + row.late_fine, 0);

  const groups = useMemo(() => {
    const map = new Map<string, { key: string; className: string | null; sectionName: string | null; rows: typeof rows; total: number }>();
    for (const row of rows) {
      const key = `${row.class_name ?? ''}::${row.section_name ?? ''}`;
      const entry = map.get(key) ?? { key, className: row.class_name, sectionName: row.section_name, rows: [], total: 0 };
      entry.rows.push(row);
      entry.total += row.total;
      map.set(key, entry);
    }
    return Array.from(map.values());
  }, [rows]);

  const dueDate = preview?.due_date ?? (settings ? dueDateForMonth(month, settings.due_day) : '');

  const generate = async () => {
    if (withStructure.length === 0) { onToast('There is nothing to generate for this month and filter.'); return; }
    setBusy('generate');
    const { result, error: failure } = await generateMonthlyVouchers({
      month,
      dueDate: dueDate || null,
      className: classFilter || null,
      sectionName: sectionFilter || null,
      includeFines,
    });
    setBusy('');
    if (failure || !result) { onToast(failure ?? 'The monthly vouchers could not be generated.'); return; }
    setOutcome(result);
    setFineOutcome(null);
    const parts = [`${result.created} voucher${result.created === 1 ? '' : 's'} created`];
    if (result.refreshed > 0) parts.push(`${result.refreshed} refreshed`);
    if (result.skipped_paid > 0) parts.push(`${result.skipped_paid} already paid and left alone`);
    if (result.skipped_no_structure > 0) parts.push(`${result.skipped_no_structure} skipped with no fee structure`);
    onToast(`${monthLabel(month)}: ${parts.join(', ')}. Total billed ${formatMoney(result.total_billed)}.`);
    await load();
    await onSaved();
  };

  const applyFines = async () => {
    setBusy('fines');
    const { result, error: failure } = await applyLateFeeFines(month, dueDate || null);
    setBusy('');
    if (failure || !result) { onToast(failure ?? 'The late fines could not be applied.'); return; }
    setFineOutcome(result);
    if (result.vouchers_changed === 0) {
      onToast(`No late fine is due on ${monthLabel(month)} vouchers today.`);
    } else {
      onToast(`${result.vouchers_changed} voucher${result.vouchers_changed === 1 ? '' : 's'} charged ${formatMoney(result.amount_added)} in late fines.`);
    }
    await load();
    await onSaved();
  };

  // What gets printed: the month's vouchers as they now stand, so the office can hand them
  // out or file them straight away.
  const openPrint = () => {
    const sheets: ChallanDocument[] = rows
      .filter((row) => row.has_structure)
      .map((row) => ({
        id: `monthly-${row.student_id}`,
        student_id: row.student_id,
        student_name: row.student_name,
        admission_number: row.admission_number,
        class_name: row.class_name,
        section_name: row.section_name,
        challan_number: null,
        month,
        due_date: dueDate,
        ...monthlyRowHeads(row),
        total: headsTotal(monthlyRowHeads(row)),
        status: (row.existing_status === 'paid' || row.existing_status === 'partial' ? row.existing_status : 'unpaid') as ChallanDocument['status'],
        created_at: new Date().toISOString(),
      }));
    if (sheets.length === 0) { onToast('There is nothing to print for this month and filter.'); return; }
    setPrintable(sheets);
  };

  return (
    <div className="fee-section">
      <section className="fee-card">
        <div className="fee-card-head">
          <div>
            <span className="eyebrow">Monthly run</span>
            <h2>Generate monthly vouchers</h2>
            <p className="fee-sub">
              One voucher for every active student for the chosen month, with the approved concession, the
              brother/sister discount and any arrears from earlier months already worked out.
            </p>
          </div>
          <span className="fee-hint"><Sparkles size={14} /> Nothing is saved until you press Generate</span>
        </div>

        <div className="fee-filters">
          <label className="control-field"><span>Fee month</span>
            <select value={month} onChange={(event) => setMonth(event.target.value)}>
              {monthOptions().map((key) => <option key={key} value={key}>{monthLabel(key)}</option>)}
            </select>
          </label>
          <label className="control-field"><span>Class</span>
            <select value={classFilter} onChange={(event) => { setClassFilter(event.target.value); setSectionFilter(''); }}>
              <option value="">All classes</option>
              {classListOptions.map((name) => <option key={name} value={name}>{name}</option>)}
            </select>
          </label>
          <label className="control-field"><span>Section</span>
            <select value={sectionFilter} onChange={(event) => setSectionFilter(event.target.value)}>
              <option value="">All sections</option>
              {(classFilter ? sectionsFor(classFilter) : Array.from(new Set(rows.map((row) => row.section_name).filter((name): name is string => Boolean(name)))).sort())
                .map((name) => <option key={name} value={name}>{name}</option>)}
            </select>
          </label>
          <label className="control-field"><span>Due date</span>
            <input value={dueDate ? formatDay(dueDate) : '—'} readOnly className="fee-readonly" aria-label="Due date from the saved fee settings" />
            <small className="fee-sub">Set in Fee Structure.</small>
          </label>
        </div>

        {settings && (
          <div className="fee-billing-summary">
            <span className="fee-billing-summary-icon"><CalendarClock size={16} /></span>
            <p>{lateFineRuleText(settings)}</p>
            <label className="fee-inline-check">
              <input type="checkbox" checked={includeFines} onChange={(event) => setIncludeFines(event.target.checked)} />
              <span>Add the fine to the vouchers generated now</span>
            </label>
          </div>
        )}

        {error && (
          <div className="fee-alert">
            <span>{error}</span>
            <button className="secondary-button" onClick={() => void load()}><RefreshCw size={15} /> Try again</button>
          </div>
        )}

        {loading ? (
          <p className="fee-empty">Working out the month…</p>
        ) : rows.length === 0 ? (
          <p className="fee-empty">No active students match this class and section. Widen the filter to see the run.</p>
        ) : (
          <>
            <div className="fee-kpi-grid compact">
              <div className="fee-kpi mint">
                <div className="fee-kpi-icon"><FileSpreadsheet size={20} /></div>
                <div><span>Vouchers to issue</span><strong>{withStructure.length}</strong><small>{willCreate.length} new · {willRefresh.length} refreshed</small></div>
              </div>
              <div className="fee-kpi sky">
                <div className="fee-kpi-icon"><Sparkles size={20} /></div>
                <div><span>Total to bill</span><strong>{<Money value={formatMoney(billedTotal)} />}</strong><small>{monthLabel(month)}</small></div>
              </div>
              <div className="fee-kpi sun">
                <div className="fee-kpi-icon"><RefreshCw size={20} /></div>
                <div><span>Arrears carried forward</span><strong>{<Money value={formatMoney(arrearsTotal)} />}</strong><small>{arrearsRows.length} student{arrearsRows.length === 1 ? '' : 's'} with an old balance</small></div>
              </div>
              <div className="fee-kpi coral">
                <div className="fee-kpi-icon"><CalendarClock size={20} /></div>
                <div><span>Late fines</span><strong>{<Money value={formatMoney(fineTotal)} />}</strong><small>{fineRows.length} overdue voucher{fineRows.length === 1 ? '' : 's'}</small></div>
              </div>
            </div>

            {(alreadyPaid.length > 0 || missingStructure.length > 0) && (
              <div className="fee-run-notes">
                {alreadyPaid.length > 0 && (
                  <p className="fee-note">
                    <TriangleAlert size={14} /> {alreadyPaid.length} student{alreadyPaid.length === 1 ? ' has' : 's have'} already paid this month.
                    Their voucher{alreadyPaid.length === 1 ? '' : 's'} will be left exactly as {alreadyPaid.length === 1 ? 'it is' : 'they are'}.
                  </p>
                )}
                {missingStructure.length > 0 && (
                  <p className="fee-warn">
                    <TriangleAlert size={14} /> {missingStructure.length} student{missingStructure.length === 1 ? '' : 's'} cannot be billed because their class has no fee structure:{' '}
                    {missingStructure.slice(0, 4).map((row) => `${row.student_name} (${row.class_name ?? 'no class'})`).join(', ')}
                    {missingStructure.length > 4 ? ` and ${missingStructure.length - 4} more` : ''}. Set the class fee up in Fee Structure first.
                  </p>
                )}
              </div>
            )}

            <div className="fee-form-actions">
              <button type="button" className="primary-button" onClick={() => void generate()} disabled={busy !== ''}>
                <Sparkles size={16} /> {busy === 'generate' ? 'Generating…' : `Generate ${withStructure.length} voucher${withStructure.length === 1 ? '' : 's'}`}
              </button>
              <button type="button" className="secondary-button" onClick={() => void applyFines()} disabled={busy !== ''}>
                <CalendarClock size={16} /> {busy === 'fines' ? 'Applying…' : 'Apply late fines now'}
              </button>
              <button type="button" className="secondary-button" onClick={openPrint} disabled={busy !== ''}>
                <Printer size={16} /> Preview &amp; print
              </button>
            </div>

            {outcome && (
              <div className="fee-run-outcome">
                <strong>{monthLabel(outcome.month)} vouchers are ready.</strong>
                <ul>
                  <li>{outcome.created} created</li>
                  <li>{outcome.refreshed} refreshed</li>
                  <li>{outcome.skipped_paid} already paid and left alone</li>
                  <li>{outcome.skipped_no_structure} skipped with no fee structure</li>
                  <li>{<Money value={formatMoney(outcome.total_billed)} />} billed in total</li>
                  <li>{<Money value={formatMoney(outcome.total_arrears)} />} carried forward as arrears</li>
                  <li>{<Money value={formatMoney(outcome.total_late_fines)} />} in late fines</li>
                  {outcome.total_advance_applied > 0 && <li>{<Money value={formatMoney(outcome.total_advance_applied)} />} auto-deducted from advance balances</li>}
                </ul>
              </div>
            )}

            {fineOutcome && (
              <div className="fee-run-outcome">
                <strong>Late fines checked on {formatDay(fineOutcome.as_of)}.</strong>
                <ul>
                  <li>{fineOutcome.vouchers_changed} voucher{fineOutcome.vouchers_changed === 1 ? '' : 's'} changed</li>
                  <li>{<Money value={formatMoney(fineOutcome.amount_added)} />} added</li>
                  <li>{<Money value={formatMoney(fineOutcome.fines_standing)} />} in fines now standing on {monthLabel(fineOutcome.month)}</li>
                </ul>
              </div>
            )}

            {groups.map((group) => (
              <div key={group.key} className="fee-run-group">
                <div className="fee-run-group-head">
                  <strong>{group.className ?? 'No class'}{group.sectionName ? ` · ${group.sectionName}` : ''}</strong>
                  <span className="fee-hint">{group.rows.length} student{group.rows.length === 1 ? '' : 's'} · {<Money value={formatMoney(group.total)} />}</span>
                </div>
                <div className="table-wrap">
                  <table className="min-w-[900px]">
                    <thead>
                      <tr>
                        <th>Student</th>
                        <th className="text-right">Tuition</th>
                        <th className="text-right">Other heads</th>
                        <th className="text-right">Concession</th>
                        <th className="text-right">Sibling</th>
                        <th className="text-right">Arrears</th>
                        <th className="text-right">Late fine</th>
                        <th className="text-right">Total</th>
                        <th>Status</th>
                      </tr>
                    </thead>
                    <tbody>
                      {group.rows.map((row) => (
                        <tr key={row.student_id}>
                          <td>
                            <strong>{row.student_name}</strong>
                            <small className="fee-sub">{row.admission_number ?? '—'}</small>
                          </td>
                          <td className="text-right tabular-nums">{<Money value={formatMoney(row.tuition_fee)} />}</td>
                          <td className="text-right tabular-nums">{<Money value={formatMoney(row.admission_misc + row.exam_lab + row.transport)} />}</td>
                          <td className="text-right tabular-nums">{row.concession > 0 ? `− ${formatMoney(row.concession)}` : '—'}</td>
                          <td className="text-right tabular-nums">{row.sibling_discount > 0 ? `− ${formatMoney(row.sibling_discount)}` : '—'}</td>
                          <td className="text-right tabular-nums">{row.arrears > 0 ? formatMoney(row.arrears) : '—'}</td>
                          <td className="text-right tabular-nums">{row.late_fine > 0 ? formatMoney(row.late_fine) : '—'}</td>
                          <td className="text-right font-semibold tabular-nums">{row.has_structure ? formatMoney(row.total) : '—'}</td>
                          <td>
                            {!row.has_structure ? (
                              <span className="fee-status none">No fee set</span>
                            ) : row.existing_status === 'paid' ? (
                              <span className="fee-status paid">Paid — left alone</span>
                            ) : row.existing_status === 'partial' ? (
                              <span className="fee-status partial">Part paid — refreshed</span>
                            ) : row.existing ? (
                              <span className="fee-status unpaid">Refresh</span>
                            ) : (
                              <span className="fee-status neutral">New</span>
                            )}
                          </td>
                        </tr>
                      ))}
                    </tbody>
                  </table>
                </div>
              </div>
            ))}
          </>
        )}
      </section>

      {printable.length > 0 && (
        <ChallanView challans={printable} settings={paymentSettings} onClose={() => setPrintable([])} />
      )}
    </div>
  );
}
