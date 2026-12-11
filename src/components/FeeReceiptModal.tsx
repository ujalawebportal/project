import { useEffect, useRef, useState } from 'react';
import { SchoolLogo } from '@/components/SchoolLogo';
import { SchoolLetterhead } from '@/components/SchoolLetterhead';
import { Printer, X } from 'lucide-react';
import { SCHOOL_NAME } from '@/lib/noticeText';
import { usePrintSheet } from '@/lib/usePrintSheet';
import { useSchoolProfile, profileContactLine } from '@/lib/schoolProfile';
import { useSession } from '@/lib/sessionContext';
import { formatMoney, formatStamp, monthLabel, receivedByShort } from '@/lib/fees';
import type { FeeTransaction, Student } from '@/lib/schoolTypes';
import { Money } from '@/components/AmountPrivacy';

type PrintMode = 'thermal' | 'a4';

function ReceiptSheet({ student, entry, sessionName, mode, onLogo }: {
  student: Student;
  entry: FeeTransaction;
  sessionName: string;
  mode: PrintMode;
  onLogo: () => void;
}) {
  const receiptNumber = `RCPT-${entry.id.slice(0, 8).toUpperCase()}`;
  const isPayment = entry.kind === 'payment';
  const paidMonth = monthLabel(entry.created_at.slice(0, 7));
  const collector = receivedByShort(entry.received_by_name, entry.received_by_role);

  const details: { label: string; value: string }[] = [
    { label: 'Receipt No.', value: receiptNumber },
    { label: 'Date / Time', value: formatStamp(entry.created_at) },
    { label: 'Academic Session', value: sessionName || '—' },
    { label: 'Student Name', value: student.full_name },
    { label: 'Father Name', value: student.fathers_name || student.guardian_name || '—' },
    { label: 'Class / Section', value: `${student.class_name} / ${student.section_name}` },
    { label: 'Paid Month(s)', value: paidMonth },
  ];

  const advanceBalance = Number(student.advance_balance ?? 0);

  return (
    <section className={`print-only print-fee-receipt ${mode === 'thermal' ? 'ack-roll' : ''}`}>
      <SchoolLetterhead
        title="Fee Receipt"
        onLogoReady={onLogo}
        badge={<div className="print-header-admitted">
          <span>Receipt No.</span>
          <strong>{receiptNumber}</strong>
        </div>}
      />
      <div className="print-columns">
        <div>
          <h2>Receipt Details</h2>
          {details.map((detail) => (
            <div className="print-row" key={detail.label}>
              <span className="print-row-label">{detail.label}</span>
              <span className="print-row-value">{detail.value}</span>
            </div>
          ))}
        </div>
        <div>
          <h2>Amount</h2>
          <div className="print-row"><span className="print-row-label">{isPayment ? 'Paid Amount' : 'Amount charged'}</span><span className="print-row-value">{isPayment ? '−' : '+'}{<Money value={formatMoney(entry.amount)} />}</span></div>
          <div className="print-row total"><span className="print-row-label">Remaining Dues / Balance</span><span className="print-row-value">{<Money value={formatMoney(Math.max(0, entry.balance_after))} />}</span></div>
          {advanceBalance > 0 && <div className="print-row"><span className="print-row-label">Advance Balance</span><span className="print-row-value">{<Money value={formatMoney(advanceBalance)} />}</span></div>}
          {isPayment && <div className="print-row"><span className="print-row-label">Received by</span><span className="print-row-value">{collector}</span></div>}
        </div>
      </div>
      <div className="print-signatures">
        <div className="print-signature"><span>Received By</span><strong>{isPayment ? (entry.received_by_name ?? '') : ''}</strong></div>
        <div className="print-signature"><span>Authorised Signature</span></div>
      </div>
    </section>
  );
}

export function FeeReceiptModal({ student, entry, initialMode = 'a4', onClose }: {
  student: Student;
  entry: FeeTransaction;
  initialMode?: PrintMode;
  onClose: () => void;
}) {
  const [mode, setMode] = useState<PrintMode>(initialMode);
  const [logoSettled, setLogoSettled] = useState(false);
  const printedRef = useRef(false);
  const profile = useSchoolProfile();
  const { selectedSession } = useSession();
  const schoolName = profile?.school_name?.trim() || SCHOOL_NAME;
  const sessionName = selectedSession?.session_name ?? '';
  const contactLine = profileContactLine(profile);

  const printSheet = usePrintSheet(true, (
    <>
      {mode === 'thermal' && <style>{'@page { size: 80mm auto; margin: 3mm; }'}</style>}
      <ReceiptSheet
        student={student}
        entry={entry}
        sessionName={sessionName}
        mode={mode}
        onLogo={() => setLogoSettled(true)}
      />
    </>
  ));

  useEffect(() => {
    if (!logoSettled || printedRef.current) return;
    printedRef.current = true;
    window.print();
  }, [logoSettled]);

  const receiptNumber = `RCPT-${entry.id.slice(0, 8).toUpperCase()}`;
  const isPayment = entry.kind === 'payment';
  const paidMonth = monthLabel(entry.created_at.slice(0, 7));
  const collector = receivedByShort(entry.received_by_name, entry.received_by_role);

  const details: { label: string; value: string }[] = [
    { label: 'Receipt No.', value: receiptNumber },
    { label: 'Date / Time', value: formatStamp(entry.created_at) },
    { label: 'Academic Session', value: sessionName || '—' },
    { label: 'Student Name', value: student.full_name },
    { label: 'Father Name', value: student.fathers_name || student.guardian_name || '—' },
    { label: 'Class / Section', value: `${student.class_name} / ${student.section_name}` },
    { label: 'Paid Month(s)', value: paidMonth },
    ...(isPayment ? [{ label: 'Received by', value: collector }] : []),
  ];

  const advanceBalance = Number(student.advance_balance ?? 0);

  return (
    <div className="notice-overlay">
      <section className="notice-modal ack-modal">
        <div className="notice-preview-top no-print">
          <div className="flex items-center gap-4">
            <SchoolLogo alt={`${SCHOOL_NAME} logo`} className="h-14 w-14 object-contain" />
            <div>
              <span className="eyebrow">Fee receipt</span>
              <h2 className="mt-1 text-xl font-bold text-slate-800">{schoolName}</h2>
              {contactLine && <p className="mt-0.5 text-xs text-slate-500">{contactLine}</p>}
            </div>
          </div>
          <button className="close-button no-print" onClick={onClose} aria-label="Close receipt"><X size={18} /></button>
        </div>

        <div className="ack-layout-picker no-print" role="tablist" aria-label="Receipt paper size">
          {([['a4', 'A4 sheet'], ['thermal', '80mm roll']] as const).map(([value, label]) => (
            <button
              key={value}
              type="button"
              role="tab"
              aria-selected={mode === value}
              className={`ack-layout-tab ${mode === value ? 'on' : ''}`}
              onClick={() => setMode(value)}
            >
              {label}
            </button>
          ))}
        </div>

        <div className={`ack-paper ${mode === 'thermal' ? 'thermal' : ''}`}>
          <div className="ack-head">
            <SchoolLogo alt="" />
            <div>
              <h2>{schoolName}</h2>
              {contactLine && <span className="ack-title" style={{ textTransform: 'none', letterSpacing: '.2px' }}>{contactLine}</span>}
              {!contactLine && <span className="ack-title">Fee Receipt</span>}
            </div>
          </div>

          <div className="ack-identity">
            {details.map((detail) => (
              <div key={detail.label}><span>{detail.label}</span><strong>{detail.value}</strong></div>
            ))}
          </div>

          <table className="ack-table">
            <tbody>
              <tr><th>{isPayment ? 'Paid Amount' : 'Amount charged'}</th><td>{isPayment ? '−' : '+'}{<Money value={formatMoney(entry.amount)} />}</td></tr>
              <tr className="ack-strong"><th>Remaining Dues / Balance</th><td>{<Money value={formatMoney(Math.max(0, entry.balance_after))} />}</td></tr>
              {advanceBalance > 0 && <tr><th>Advance Balance</th><td>{<Money value={formatMoney(advanceBalance)} />}</td></tr>}
            </tbody>
          </table>

          <div className="ack-foot">
            <div className="ack-meta">
              <span>Receipt No. <strong>{receiptNumber}</strong></span>
              {isPayment && <span>Received by <strong>{collector}</strong></span>}
              <span>Printed on <strong>{formatStamp(new Date().toISOString())}</strong></span>
            </div>
            <div className="ack-sign">
              <span>Received By</span>
              <strong>{isPayment ? (entry.received_by_name ?? '') : ''}</strong>
            </div>
          </div>
        </div>

        <div className="notice-preview-actions mt-6 no-print">
          <button className="secondary-button" onClick={onClose}>Close</button>
          <button className="primary-button" onClick={() => window.print()}><Printer size={16} /> Print {mode === 'thermal' ? 'thermal (80mm)' : 'A4'} receipt</button>
        </div>
      </section>
      {printSheet}
    </div>
  );
}
