import { useEffect, useMemo, useState } from 'react';
import { Printer, Receipt, Wallet } from 'lucide-react';
import { ChallanView } from '@/components/FeeDocuments';
import {
  EMPTY_PAYMENT_SETTINGS, challanDisplayNumber, fetchChallansForStudent, fetchPaymentSettings,
  formatDay, formatMoney, monthLabel, receivedByLabel,
  type ChallanDocument, type FeeChallan, type PaymentSettings,
} from '@/lib/fees';
import { fetchPortalPayments, type PortalPayment, type PortalStudent } from '@/lib/portalData';
import { Money } from '@/components/AmountPrivacy';
import { PrivacyEyeButton } from '@/components/AmountPrivacy';

// The fee side of the portal, in two parts: the history of what the family has already paid
// — with the post of whoever took the money, so a receipt can be traced to the counter — and
// the outstanding voucher, ready to print and take to the bank or the office.
export function PortalFeePanel({ student, studentName }: { student: PortalStudent; studentName: string }) {
  const [challans, setChallans] = useState<FeeChallan[]>([]);
  const [payments, setPayments] = useState<PortalPayment[]>([]);
  const [settings, setSettings] = useState<PaymentSettings>(EMPTY_PAYMENT_SETTINGS);
  const [printing, setPrinting] = useState<ChallanDocument[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    let active = true;
    setLoading(true);
    void (async () => {
      const [list, payment, history] = await Promise.all([
        fetchChallansForStudent(student.id),
        fetchPaymentSettings(),
        fetchPortalPayments(student.id),
      ]);
      if (!active) return;
      setChallans(list.challans);
      setPayments(history.payments);
      if (!payment.error) setSettings(payment.settings);
      setError(list.error ?? history.error);
      setLoading(false);
    })();
    return () => { active = false; };
  }, [student.id]);

  // The printed voucher carries the concession approval fields so an approved concession
  // shows the principal's sign-off line, exactly as the office copy does.
  const documents: ChallanDocument[] = useMemo(() => challans.map((challan) => ({
    ...challan,
    admission_number: null,
    concession_approval_status: student.concession_approval_status,
    concession_approved_by: student.concession_approved_by,
    concession_approved_at: student.concession_approved_at,
    fee_concession_category: student.fee_concession_category,
  })), [challans, student]);

  const open = documents.filter((challan) => challan.status !== 'paid');
  const payable = open.reduce((sum, challan) => sum + Number(challan.total), 0);
  const settled = documents.length - open.length;

  return (
    <div className="portal-stack">
      <section className="panel student-fee-panel">
        <div className="panel-header">
          <div>
            <span className="eyebrow">Fees</span>
            <h2>{studentName}'s fee vouchers</h2>
            <p className="panel-subtitle">
              Every voucher the school issues appears here straight away. Print an unpaid voucher and take it to the
              bank or the school office to pay.
            </p>
          </div>
          <Wallet size={20} />
        </div>
        <div style={{ display: 'flex', justifyContent: 'flex-end', marginBottom: 8 }}>
          <PrivacyEyeButton title="Show or hide fee amounts" />
        </div>

        {loading && <p className="empty-state">Loading the fee record…</p>}
        {!loading && error && <p className="dmc-warning">{error}</p>}

        {!loading && !error && documents.length === 0 && (
          <p className="empty-state">No fee voucher has been issued yet. It appears here as soon as the school office generates one.</p>
        )}

        {!loading && documents.length > 0 && (
          <>
            <div className="student-fee-summary">
              <div className="student-fee-stat"><span>Vouchers issued</span><strong>{documents.length}</strong></div>
              <div className="student-fee-stat"><span>Settled</span><strong>{settled}</strong></div>
              <div className="student-fee-stat"><span>Still to pay</span><strong>{<Money value={formatMoney(payable)} />}</strong></div>
              <div className="student-fee-stat"><span>Unpaid vouchers</span><strong>{open.length}</strong></div>
              {Number(student.advance_balance ?? 0) > 0 && (
                <div className="student-fee-stat"><span>Advance balance</span><strong>{<Money value={formatMoney(Number(student.advance_balance))} />}</strong></div>
              )}
            </div>

            {open.length > 0 && (
              <div className="portal-voucher-cta">
                <div>
                  <strong>{<Money value={formatMoney(payable)} />} is outstanding</strong>
                  <span>Print the unpaid voucher below and pay it at the counter or by bank transfer.</span>
                </div>
                <button type="button" className="primary-button" onClick={() => setPrinting(open)}>
                  <Printer size={15} /> Print unpaid voucher
                </button>
              </div>
            )}

            <h3 className="portal-sub-heading">All vouchers</h3>
            <ul className="student-fee-list">
              {documents.map((challan) => (
                <li className="student-fee-card" key={challan.id}>
                  <div className="student-fee-card-head">
                    <div>
                      <strong>{monthLabel(challan.month)}</strong>
                      <span className="student-fee-number">Voucher no. {challanDisplayNumber(challan) || '—'}</span>
                    </div>
                    <span className={`fee-status ${challan.status}`}>{challan.status}</span>
                  </div>
                  <div className="student-fee-rows">
                    <div className="parent-detail-row"><span>Due date</span><strong>{formatDay(challan.due_date)}</strong></div>
                    <div className="parent-detail-row"><span>Payable</span><strong>{<Money value={formatMoney(challan.total)} />}</strong></div>
                  </div>
                  <div className="student-fee-breakdown">
                    <span>Tuition {<Money value={formatMoney(challan.tuition_fee)} />}</span>
                    <span>Admission / misc {<Money value={formatMoney(challan.admission_misc)} />}</span>
                    <span>Exam / lab {<Money value={formatMoney(challan.exam_lab)} />}</span>
                    <span>Transport {<Money value={formatMoney(challan.transport)} />}</span>
                    <span>Arrears {<Money value={formatMoney(challan.arrears)} />}</span>
                    <span>Late fine {<Money value={formatMoney(challan.late_fine)} />}</span>
                    <span>Concession −{<Money value={formatMoney(challan.concession)} />}</span>
                  </div>
                  <button type="button" className="secondary-button" onClick={() => setPrinting([challan])}>
                    <Printer size={15} /> Print voucher
                  </button>
                </li>
              ))}
            </ul>

            <div className="student-fee-pay">
              <div className="student-fee-pay-head">
                <Receipt size={16} />
                <strong>How to pay</strong>
              </div>
              {settings.easypaisa_account_no.trim() || settings.bank_account_no.trim() || settings.bank_name.trim() || settings.bank_account_name.trim() ? (
                <>
                  {settings.easypaisa_account_no.trim() && (
                    <p>Easypaisa account no. <strong>{settings.easypaisa_account_no}</strong>{settings.easypaisa_account_name.trim() ? ` · ${settings.easypaisa_account_name}` : ''}</p>
                  )}
                  {(settings.bank_account_no.trim() || settings.bank_name.trim() || settings.bank_account_name.trim()) && (
                    <p>
                      {settings.bank_name.trim() ? `${settings.bank_name.trim()} ` : 'Bank '}account / IBAN no. <strong>{settings.bank_account_no.trim() || '—'}</strong>{settings.bank_account_name.trim() ? ` · ${settings.bank_account_name}` : ''}
                    </p>
                  )}
                </>
              ) : (
                <p>Pay at the school office counter during working hours.</p>
              )}
            </div>
          </>
        )}
      </section>

      <section className="panel">
        <div className="panel-header">
          <div>
            <span className="eyebrow">Payment history</span>
            <h2>What has been paid</h2>
            <p className="panel-subtitle">
              Each payment shows who received it at the school — the Administrator, an Accountant or an Office
              Assistant — so any receipt can be traced back to the counter.
            </p>
          </div>
          <Receipt size={20} />
        </div>

        {loading ? (
          <p className="empty-state">Loading payments…</p>
        ) : payments.length === 0 ? (
          <p className="empty-state">No fee payment has been recorded yet.</p>
        ) : (
          <div className="table-wrap">
            <table>
              <thead>
                <tr><th>Receipt</th><th>Date</th><th>Method</th><th>Received by</th><th className="text-right">Amount</th><th className="text-right">Balance after</th><th>Remarks</th></tr>
              </thead>
              <tbody>
                {payments.map((payment) => (
                  <tr key={payment.id} className={payment.voided ? 'portal-row-void' : ''}>
                    <td className="fee-mono">{payment.receipt_number}</td>
                    <td>{formatDay(payment.payment_date)}</td>
                    <td className="capitalize">{payment.method}</td>
                    <td>
                      {receivedByLabel(payment)}
                      {payment.voided && <span className="portal-void-tag">Cancelled</span>}
                    </td>
                    <td className="text-right tabular-nums font-semibold">{<Money value={formatMoney(payment.amount)} />}</td>
                    <td className="text-right tabular-nums">{payment.balance_after == null ? '—' : <Money value={formatMoney(payment.balance_after)} />}</td>
                    <td>{payment.remarks || '—'}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </section>

      {printing.length > 0 && (
        <ChallanView
          challans={printing}
          settings={settings}
          hideAdmissionNumber
          onClose={() => setPrinting([])}
        />
      )}
    </div>
  );
}
