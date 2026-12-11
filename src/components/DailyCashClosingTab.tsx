import { useEffect, useState } from 'react';
import { Printer, RefreshCw, Wallet } from 'lucide-react';
import { SchoolLogo } from '@/components/SchoolLogo';
import { SCHOOL_NAME } from '@/lib/noticeText';
import { formatDay, formatMoney } from '@/lib/fees';
import { fetchDailyCashClosing, type CashClosingReport } from '@/lib/dailyCashClosing';
import { usePrintSheet } from '@/lib/usePrintSheet';
import { todayKey } from '@/lib/attendance';
import { Money } from '@/components/AmountPrivacy';

// The Daily Cash Closing (Roznamcha) report — admin & accountant only.
// Shows the day's fee collection (Cash vs Bank/Online), other income,
// expenses, and net cash in hand at counter closing. Printable.
export function DailyCashClosingTab({ onToast }: { onToast: (message: string) => void }) {
  const [date, setDate] = useState(todayKey());
  const [report, setReport] = useState<CashClosingReport | null>(null);
  const [loading, setLoading] = useState(true);
  const [printing, setPrinting] = useState(false);

  const load = async (selectedDate: string) => {
    setLoading(true);
    const result = await fetchDailyCashClosing(selectedDate);
    setReport(result.report);
    setLoading(false);
    if (result.error) onToast(result.error);
  };

  useEffect(() => { void load(date); /* eslint-disable-next-line */ }, []);

  const printSheet = usePrintSheet(printing, report ? (
    <section className="print-only print-dmc-sheet print-cash-closing" aria-hidden="true">
      <div className="print-header">
        <SchoolLogo alt={`${SCHOOL_NAME} logo`} />
        <div className="print-header-copy">
          <h1>{SCHOOL_NAME}</h1>
          <p>Daily Cash Closing (Roznamcha)</p>
        </div>
        <div className="print-header-admitted">
          <span>Date</span>
          <strong>{formatDay(date)}</strong>
        </div>
      </div>

      <div className="print-fee-section">
        <h2>Summary</h2>
        <table className="print-dmc-table">
          <tbody>
            <tr><td>Fee collection — Cash</td><td>{<Money value={formatMoney(report.breakdown.feeCash)} />}</td></tr>
            <tr><td>Fee collection — Bank / Cheque</td><td>{<Money value={formatMoney(report.breakdown.feeBank)} />}</td></tr>
            <tr><td>Fee collection — Online / Easypaisa</td><td>{<Money value={formatMoney(report.breakdown.feeOnline)} />}</td></tr>
            <tr><td><strong>Total fee collection</strong></td><td><strong>{<Money value={formatMoney(report.breakdown.feeTotal)} />}</strong></td></tr>
            <tr><td>Other income — Cash</td><td>{<Money value={formatMoney(report.breakdown.incomeCash)} />}</td></tr>
            <tr><td>Other income — Bank / Online</td><td>{<Money value={formatMoney(report.breakdown.incomeBank + report.breakdown.incomeOnline)} />}</td></tr>
            <tr><td><strong>Total other income</strong></td><td><strong>{<Money value={formatMoney(report.breakdown.incomeTotal)} />}</strong></td></tr>
            <tr><td>Total expenses (Cash)</td><td>{<Money value={formatMoney(report.breakdown.expenseCash)} />}</td></tr>
            <tr><td>Total expenses (Bank / Online)</td><td>{<Money value={formatMoney(report.breakdown.expenseBank + report.breakdown.expenseOnline)} />}</td></tr>
            <tr><td><strong>Total expenses</strong></td><td><strong>{<Money value={formatMoney(report.breakdown.expenseTotal)} />}</strong></td></tr>
          </tbody>
          <tfoot>
            <tr>
              <td><strong>Net cash in hand at closing</strong></td>
              <td><strong>{<Money value={formatMoney(report.breakdown.netCashInHand)} />}</strong></td>
            </tr>
          </tfoot>
        </table>
      </div>

      {report.details.length > 0 && (
        <div className="print-fee-section">
          <h2>Transaction details</h2>
          <table className="print-dmc-table">
            <thead>
              <tr><th>Description</th><th>Mode</th><th className="text-right">Amount</th></tr>
            </thead>
            <tbody>
              {report.details.map((row, i) => (
                <tr key={i}>
                  <td>{row.description}</td>
                  <td>{row.payment_mode}</td>
                  <td className="text-right">{row.kind === 'expense' ? '-' : ''}{<Money value={formatMoney(row.amount)} />}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}

      <div className="print-signatures">
        <div className="print-signature"><span>Prepared by</span></div>
        <div className="print-signature"><span>Accounts Officer</span></div>
        <div className="print-signature"><span>Principal</span></div>
      </div>
    </section>
  ) : null);

  const print = () => {
    if (!report) return;
    setPrinting(true);
    window.setTimeout(() => {
      window.print();
      setPrinting(false);
    }, 150);
  };

  const b = report?.breakdown;

  return (
    <div className="finance-tab">
      {printSheet}

      <div className="fin-toolbar">
        <label className="control-field">
          <span>Date</span>
          <input type="date" lang="en-GB" value={date} max={todayKey()} onChange={(e) => { setDate(e.target.value); void load(e.target.value); }} />
        </label>
        <div className="fin-toolbar-actions">
          <button className="secondary-button" onClick={() => void load(date)} disabled={loading}>
            <RefreshCw size={15} /> {loading ? 'Loading…' : 'Refresh'}
          </button>
          <button className="secondary-button" onClick={print} disabled={!report || loading}>
            <Printer size={15} /> Print Roznamcha
          </button>
        </div>
      </div>

      {!b ? (
        <p className="fee-empty">{loading ? 'Reading the day\u2019s figures…' : 'No data for this date.'}</p>
      ) : (
        <>
          <div className="fee-kpi-grid compact">
            <div className="fee-kpi mint">
              <div>
                <span>Fee collection (Cash)</span>
                <strong>{<Money value={formatMoney(b.feeCash)} />}</strong>
                <small>{b.feeCount} receipt{b.feeCount === 1 ? '' : 's'}</small>
              </div>
            </div>
            <div className="fee-kpi sky">
              <div>
                <span>Fee collection (Bank / Online)</span>
                <strong>{<Money value={formatMoney(b.feeBank + b.feeOnline)} />}</strong>
                <small>Bank + Cheque + Online</small>
              </div>
            </div>
            <div className="fee-kpi coral">
              <div>
                <span>Total expenses</span>
                <strong>{<Money value={formatMoney(b.expenseTotal)} />}</strong>
                <small>{b.expenseCount} expense{b.expenseCount === 1 ? '' : 's'}</small>
              </div>
            </div>
            <div className={`fee-kpi ${b.netCashInHand >= 0 ? 'mint' : 'sun'}`}>
              <div>
                <span>Net cash in hand</span>
                <strong>{<Money value={formatMoney(b.netCashInHand)} />}</strong>
                <small>Cash collected — Cash spent</small>
              </div>
            </div>
          </div>

          <section className="fee-card">
            <div className="fee-card-head">
              <div><span className="eyebrow">Roznamcha</span><h2>Daily Cash Closing — {formatDay(date)}</h2></div>
              <Wallet size={18} />
            </div>

            <div className="table-wrap">
              <table>
                <thead>
                  <tr><th>Particulars</th><th>Cash</th><th>Bank / Cheque</th><th>Online / Easypaisa</th><th className="text-right">Total</th></tr>
                </thead>
                <tbody>
                  <tr>
                    <td><strong>Fee collection</strong></td>
                    <td className="text-right tabular-nums">{<Money value={formatMoney(b.feeCash)} />}</td>
                    <td className="text-right tabular-nums">{<Money value={formatMoney(b.feeBank)} />}</td>
                    <td className="text-right tabular-nums">{<Money value={formatMoney(b.feeOnline)} />}</td>
                    <td className="text-right font-semibold tabular-nums">{<Money value={formatMoney(b.feeTotal)} />}</td>
                  </tr>
                  <tr>
                    <td><strong>Other income</strong></td>
                    <td className="text-right tabular-nums">{<Money value={formatMoney(b.incomeCash)} />}</td>
                    <td className="text-right tabular-nums">{<Money value={formatMoney(b.incomeBank)} />}</td>
                    <td className="text-right tabular-nums">{<Money value={formatMoney(b.incomeOnline)} />}</td>
                    <td className="text-right font-semibold tabular-nums">{<Money value={formatMoney(b.incomeTotal)} />}</td>
                  </tr>
                  <tr>
                    <td><strong>Expenses</strong></td>
                    <td className="text-right tabular-nums text-rose-600">({<Money value={formatMoney(b.expenseCash)} />})</td>
                    <td className="text-right tabular-nums text-rose-600">({<Money value={formatMoney(b.expenseBank)} />})</td>
                    <td className="text-right tabular-nums text-rose-600">({<Money value={formatMoney(b.expenseOnline)} />})</td>
                    <td className="text-right font-semibold tabular-nums text-rose-600">({<Money value={formatMoney(b.expenseTotal)} />})</td>
                  </tr>
                </tbody>
                <tfoot>
                  <tr className="fee-total-row">
                    <td><strong>Net cash in hand at closing</strong></td>
                    <td className="text-right font-semibold tabular-nums">{<Money value={formatMoney(b.totalCashIn - b.totalCashOut)} />}</td>
                    <td className="text-right tabular-nums">{<Money value={formatMoney(b.feeBank + b.incomeBank - b.expenseBank)} />}</td>
                    <td className="text-right tabular-nums">{<Money value={formatMoney(b.feeOnline + b.incomeOnline - b.expenseOnline)} />}</td>
                    <td className="text-right font-semibold tabular-nums">{<Money value={formatMoney(b.netCashInHand + b.feeBank + b.incomeBank - b.expenseBank + b.feeOnline + b.incomeOnline - b.expenseOnline)} />}</td>
                  </tr>
                </tfoot>
              </table>
            </div>
          </section>

          {report.details.length > 0 && (
            <section className="fee-card">
              <div className="fee-card-head">
                <div><span className="eyebrow">Detail</span><h2>Transactions on {formatDay(date)}</h2></div>
                <span className="fee-hint">{report.details.length} entries</span>
              </div>
              <div className="table-wrap">
                <table>
                  <thead>
                    <tr><th>Description</th><th>Mode</th><th>Reference</th><th className="text-right">Amount</th></tr>
                  </thead>
                  <tbody>
                    {report.details.map((row, i) => (
                      <tr key={i}>
                        <td>{row.description}</td>
                        <td className="capitalize">{row.payment_mode}</td>
                        <td className="fee-mono">{row.reference ?? '—'}</td>
                        <td className={`text-right font-semibold tabular-nums ${row.kind === 'expense' ? 'text-rose-600' : 'text-emerald-700'}`}>
                          {row.kind === 'expense' ? '-' : ''}{<Money value={formatMoney(row.amount)} />}
                        </td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            </section>
          )}
        </>
      )}
    </div>
  );
}
