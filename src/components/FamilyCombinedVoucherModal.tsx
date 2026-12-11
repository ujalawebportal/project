import { useEffect, useRef, useState } from 'react';
import { SchoolLogo } from '@/components/SchoolLogo';
import { Printer, X } from 'lucide-react';
import { SCHOOL_NAME } from '@/lib/noticeText';
import { usePrintSheet } from '@/lib/usePrintSheet';
import type { Student } from '@/lib/schoolTypes';
import type { FeeStructure } from '@/lib/fees';
import { monthlyChargeFor } from '@/lib/fees';
import type { SiblingDiscountRule } from '@/lib/feeDiscountRules';
import { discountForSiblingOrder } from '@/lib/feeDiscountRules';

const money = (value: number) => `Rs ${Math.round(value).toLocaleString()}`;

type ChildRow = {
  student: Student;
  siblingOrder: number;
  tuition: number;
  concession: number;
  siblingDiscount: number;
  monthlyCharge: number;
  arrears: number;
  totalDue: number;
};

function buildChildRows(students: Student[], rules: SiblingDiscountRule[], structures: FeeStructure[]): ChildRow[] {
  return students.map((student, index) => {
    const structure = structures.find((entry) => entry.class_name === student.class_name);
    const siblingOrder = index + 1;
    const rule = discountForSiblingOrder(rules, siblingOrder);
    const discountPercentage = rule ? Math.max(0, Number(rule.discount_percentage) || 0) : 0;
    const charge = monthlyChargeFor(student, structure, discountPercentage);
    const arrears = Math.max(0, Number(student.fee_balance ?? 0) - charge.currentMonthlyFee);
    return {
      student,
      siblingOrder,
      tuition: charge.tuition,
      concession: charge.concession,
      siblingDiscount: charge.siblingDiscount,
      monthlyCharge: charge.currentMonthlyFee,
      arrears: arrears > 0 ? arrears : 0,
      totalDue: Math.max(0, Number(student.fee_balance ?? 0)),
    };
  });
}

export function FamilyCombinedVoucherModal({
  students,
  rules,
  structures,
  guardianName,
  onClose,
}: {
  students: Student[];
  rules: SiblingDiscountRule[];
  structures: FeeStructure[];
  guardianName: string;
  onClose: () => void;
}) {
  const printedRef = useRef(false);
  const [logoSettled, setLogoSettled] = useState(false);
  const [autoPrint, setAutoPrint] = useState(false);

  const rows = buildChildRows(students, rules, structures);
  const grandTotal = rows.reduce((sum, row) => sum + row.totalDue, 0);
  const totalMonthly = rows.reduce((sum, row) => sum + row.monthlyCharge, 0);
  const totalArrears = rows.reduce((sum, row) => sum + row.arrears, 0);
  const today = new Date().toLocaleDateString('en-GB', { day: '2-digit', month: 'short', year: 'numeric' });

  const printSheet = usePrintSheet(true, (
    <section className="print-only print-family-voucher" aria-hidden="true">
      <div className="print-sheet-page">
        <header className="print-header">
          <SchoolLogo alt={`${SCHOOL_NAME} logo`} onLoad={() => setLogoSettled(true)} />
          <div className="print-header-copy">
            <h1>{SCHOOL_NAME}</h1>
            <p>Combined Family Fee Voucher</p>
          </div>
          <div className="print-header-badge">
            <div><span>Voucher date</span><strong>{today}</strong></div>
            <div><span>Children</span><strong>{rows.length}</strong></div>
          </div>
        </header>

        <section className="print-card print-card-statement-party">
          <h2>Billed To</h2>
          <div className="print-other-grid">
            <div className="print-row"><span className="print-row-label">Guardian</span><span className="print-row-value">{guardianName || '—'}</span></div>
            <div className="print-row"><span className="print-row-label">Children</span><span className="print-row-value">{rows.length}</span></div>
            <div className="print-row"><span className="print-row-label">Voucher date</span><span className="print-row-value">{today}</span></div>
          </div>
        </section>

        <section className="print-card print-card-statement-table">
          <h2>Fee Details</h2>
          <table className="print-statement-table">
            <thead>
              <tr>
                <th className="text-center">#</th>
                <th>Student</th>
                <th>Class</th>
                <th className="text-right">Tuition</th>
                <th className="text-right">Concession</th>
                <th className="text-right">Sibling disc.</th>
                <th className="text-right">Monthly</th>
                <th className="text-right">Arrears</th>
                <th className="text-right">Total due</th>
              </tr>
            </thead>
            <tbody>
              {rows.map((row) => (
                <tr key={row.student.id}>
                  <td className="text-center">{row.siblingOrder}</td>
                  <td>
                    <strong>{row.student.full_name}</strong>
                    {row.student.admission_number && <small className="print-statement-sub">{row.student.admission_number}</small>}
                  </td>
                  <td>{row.student.class_name || '—'}</td>
                  <td className="text-right">{money(row.tuition)}</td>
                  <td className="text-right">{row.concession > 0 ? `− ${money(row.concession)}` : '—'}</td>
                  <td className="text-right">{row.siblingDiscount > 0 ? `− ${money(row.siblingDiscount)}` : '—'}</td>
                  <td className="text-right">{money(row.monthlyCharge)}</td>
                  <td className="text-right">{row.arrears > 0 ? money(row.arrears) : '—'}</td>
                  <td className="text-right">{money(row.totalDue)}</td>
                </tr>
              ))}
            </tbody>
            <tfoot>
              <tr>
                <td colSpan={6}><strong>Family total</strong></td>
                <td className="text-right">{money(totalMonthly)}</td>
                <td className="text-right">{totalArrears > 0 ? money(totalArrears) : '—'}</td>
                <td className="text-right"><strong>{money(grandTotal)}</strong></td>
              </tr>
            </tfoot>
          </table>
        </section>

        <section className="print-statement-total">
          <div className="print-voucher-grand-total">
            <span>Grand total payable by the family</span>
            <strong>{money(grandTotal)}</strong>
          </div>
        </section>

        <div className="print-sign-space" aria-hidden="true" />
        <div className="print-signatures">
          <div className="print-signature"><span>Parent / Guardian Signature</span></div>
          <div className="print-signature"><span>Authorised Signature</span></div>
        </div>
      </div>
    </section>
  ));

  useEffect(() => {
    if (!autoPrint || !logoSettled || printedRef.current) return;
    printedRef.current = true;
    window.print();
  }, [autoPrint, logoSettled]);

  return (
    <div className="notice-overlay">
      <section className="notice-modal print-family-statement-modal">
        <div className="notice-preview-top">
          <div className="flex items-center gap-4">
            <SchoolLogo alt={`${SCHOOL_NAME} logo`} className="h-14 w-14 object-contain" />
            <div>
              <span className="eyebrow">Combined family voucher</span>
              <h2 className="mt-1 text-xl font-bold text-slate-800">{SCHOOL_NAME}</h2>
            </div>
          </div>
          <button className="close-button no-print" onClick={onClose} aria-label="Close"><X size={18} /></button>
        </div>

        <div className="mt-4 rounded-xl bg-slate-50 px-4 py-3 text-sm text-slate-700">
          <strong>Guardian:</strong> {guardianName || '—'} &nbsp;·&nbsp;
          <strong>Children:</strong> {rows.length} &nbsp;·&nbsp;
          <strong>Date:</strong> {today}
        </div>

        <div className="mt-4 overflow-x-auto rounded-xl border border-slate-200">
          <table className="w-full min-w-[720px] text-sm">
            <thead>
              <tr className="border-b border-slate-200 bg-slate-50">
                <th className="px-3 py-2 text-left text-xs font-semibold uppercase tracking-wide text-slate-500">#</th>
                <th className="px-3 py-2 text-left text-xs font-semibold uppercase tracking-wide text-slate-500">Student</th>
                <th className="px-3 py-2 text-left text-xs font-semibold uppercase tracking-wide text-slate-500">Class</th>
                <th className="px-3 py-2 text-right text-xs font-semibold uppercase tracking-wide text-slate-500">Tuition</th>
                <th className="px-3 py-2 text-right text-xs font-semibold uppercase tracking-wide text-slate-500">Concession</th>
                <th className="px-3 py-2 text-right text-xs font-semibold uppercase tracking-wide text-slate-500">Sibling</th>
                <th className="px-3 py-2 text-right text-xs font-semibold uppercase tracking-wide text-slate-500">Monthly</th>
                <th className="px-3 py-2 text-right text-xs font-semibold uppercase tracking-wide text-slate-500">Arrears</th>
                <th className="px-3 py-2 text-right text-xs font-semibold uppercase tracking-wide text-slate-500">Total due</th>
              </tr>
            </thead>
            <tbody>
              {rows.map((row) => (
                <tr key={row.student.id} className="border-b border-slate-100 last:border-0">
                  <td className="px-3 py-2 text-slate-500">{row.siblingOrder}</td>
                  <td className="px-3 py-2 text-slate-800">{row.student.full_name}<small className="block text-slate-400">{row.student.admission_number}</small></td>
                  <td className="px-3 py-2 text-slate-600">{row.student.class_name || '—'}</td>
                  <td className="px-3 py-2 text-right tabular-nums text-slate-700">{money(row.tuition)}</td>
                  <td className="px-3 py-2 text-right tabular-nums text-slate-700">{row.concession > 0 ? `− ${money(row.concession)}` : '—'}</td>
                  <td className="px-3 py-2 text-right tabular-nums text-emerald-700">{row.siblingDiscount > 0 ? `− ${money(row.siblingDiscount)}` : '—'}</td>
                  <td className="px-3 py-2 text-right font-semibold tabular-nums text-slate-800">{money(row.monthlyCharge)}</td>
                  <td className="px-3 py-2 text-right tabular-nums text-rose-600">{row.arrears > 0 ? money(row.arrears) : '—'}</td>
                  <td className="px-3 py-2 text-right font-semibold tabular-nums text-slate-900">{money(row.totalDue)}</td>
                </tr>
              ))}
            </tbody>
            <tfoot>
              <tr className="border-t border-slate-200 bg-slate-50">
                <td className="px-3 py-2 font-semibold text-slate-700" colSpan={6}>Grand total</td>
                <td className="px-3 py-2 text-right font-semibold tabular-nums text-slate-900">{money(totalMonthly)}</td>
                <td className="px-3 py-2 text-right font-semibold tabular-nums text-rose-600">{totalArrears > 0 ? money(totalArrears) : '—'}</td>
                <td className="px-3 py-2 text-right font-bold tabular-nums text-slate-900">{money(grandTotal)}</td>
              </tr>
            </tfoot>
          </table>
        </div>

        <div className="mt-4 rounded-xl bg-slate-800 px-4 py-3 text-right">
          <span className="text-sm text-slate-300">Grand total payable by the family &nbsp; </span>
          <strong className="text-lg text-white">{money(grandTotal)}</strong>
        </div>

        <div className="notice-preview-actions mt-6 no-print">
          <button className="secondary-button" onClick={onClose}>Close</button>
          <button className="primary-button" onClick={() => { setAutoPrint(true); if (logoSettled) window.print(); }}>
            <Printer size={16} /> Print voucher
          </button>
        </div>
      </section>
      {printSheet}
    </div>
  );
}
