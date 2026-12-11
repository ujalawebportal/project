import { useCallback, useMemo, useState } from 'react';
import { BadgeCheck, Banknote, CalendarClock, CheckCircle2, Loader as Loader2, RefreshCw, Sparkles, TriangleAlert } from 'lucide-react';
import {
  fetchStaffPayrollMonth,
  monthLabel,
  payStaffSalary,
  previewSalary,
  type PayPackage,
  type PayrollMonthRow,
} from '@/lib/payroll';
import { Money } from '@/components/AmountPrivacy';

const money = (value: number) => `Rs ${Math.round(Number(value) || 0).toLocaleString()}`;

const ROLE_LABELS: Record<string, string> = {
  admin: 'Administrator',
  teacher: 'Teacher',
  office_assistant: 'Office Assistant',
  accountant: 'Accountant',
  support_staff: 'Support Staff',
};

type RunRow = {
  row: PayrollMonthRow;
  absentDays: number;
  lateDays: number;
  advance: number;
  gross: number;
  absentDeduction: number;
  lateDeduction: number;
  pfDeduction: number;
  totalDeductions: number;
  net: number;
};

// The month run. One press gathers the attendance and leave registers for the chosen
// month, works out each salary exactly as the database will, and shows the office the
// whole payroll before anything is paid. Paying the rest then writes the same figures
// the preview showed, one person at a time, so a failure part way through leaves the
// earlier payments intact and names the one that did not go through.
export function PayrollMonthRun({ packages, month, onToast, onPaid }: {
  packages: PayPackage[];
  month: string;
  onToast: (message: string) => void;
  onPaid: () => void;
}) {
  const [rows, setRows] = useState<PayrollMonthRow[] | null>(null);
  const [loading, setLoading] = useState(false);
  const [paying, setPaying] = useState(false);
  const [progress, setProgress] = useState(0);
  const [failures, setFailures] = useState<string[]>([]);

  const packageByStaff = useMemo(() => {
    const map = new Map<string, PayPackage>();
    for (const pkg of packages) map.set(pkg.staff_user_id, pkg);
    return map;
  }, [packages]);

  const prepared = useMemo<RunRow[]>(() => {
    if (!rows) return [];
    const built: RunRow[] = [];
    for (const row of rows) {
      const pkg = packageByStaff.get(row.staffUserId);
      if (!pkg) continue;
      const absentDays = row.attendanceAbsent + row.unpaidLeaveDays;
      const lateDays = row.attendanceLate;
      const advance = row.suggestedAdvance;
      const preview = previewSalary({
        pkg: {
          basicSalary: Number(pkg.basic_salary),
          houseRent: Number(pkg.house_rent_allowance),
          conveyance: Number(pkg.conveyance_allowance),
          medical: Number(pkg.medical_allowance),
          otherAllowance: Number(pkg.other_allowance),
          pfPercentage: Number(pkg.pf_percentage),
          absentRate: Number(pkg.absent_deduction_rate),
          lateRate: Number(pkg.late_deduction_rate),
        },
        absentDays,
        lateDays,
        advanceDeduction: advance,
        otherDeduction: 0,
      });
      built.push({
        row,
        absentDays,
        lateDays,
        advance,
        gross: preview.gross,
        absentDeduction: preview.absentDeduction,
        lateDeduction: preview.lateDeduction,
        pfDeduction: preview.pfDeduction,
        totalDeductions: preview.totalDeductions,
        net: preview.net,
      });
    }
    return built;
  }, [rows, packageByStaff]);

  const noPackage = useMemo(
    () => (rows ?? []).filter((row) => !row.hasPackage && !row.alreadyPaid),
    [rows],
  );

  const outstanding = prepared.filter((entry) => !entry.row.alreadyPaid);
  const totals = outstanding.reduce((summary, entry) => ({
    gross: summary.gross + entry.gross,
    deductions: summary.deductions + entry.totalDeductions,
    net: summary.net + entry.net,
  }), { gross: 0, deductions: 0, net: 0 });

  const prepare = useCallback(async () => {
    setLoading(true);
    setFailures([]);
    const result = await fetchStaffPayrollMonth(month);
    setLoading(false);
    if (result.error) { onToast(result.error); setRows(null); return; }
    setRows(result.rows);
    onToast(`Prepared ${monthLabel(month)} from the attendance and leave registers.`);
  }, [month, onToast]);

  const payAll = async () => {
    if (outstanding.length === 0) { onToast('Every staff member with a pay package has already been paid for this month.'); return; }
    setPaying(true);
    setFailures([]);
    setProgress(0);
    const failed: string[] = [];
    let paid = 0;

    for (const entry of outstanding) {
      const { error } = await payStaffSalary({
        staffUserId: entry.row.staffUserId,
        periodMonth: month,
        absentDays: entry.absentDays,
        lateDays: entry.lateDays,
        advanceDeduction: entry.advance,
        otherDeduction: 0,
        paymentMethod: 'cash',
        note: 'Paid from the monthly salary run',
      });
      if (error) failed.push(`${entry.row.staffName} — ${error}`);
      else paid += 1;
      setProgress((current) => current + 1);
    }

    setPaying(false);
    setFailures(failed);
    onPaid();
    if (failed.length === 0) {
      onToast(`${paid} ${paid === 1 ? 'salary was' : 'salaries were'} paid for ${monthLabel(month)}.`);
    } else {
      onToast(`${paid} paid, ${failed.length} could not be paid. The reason is listed below.`);
    }
    await prepare();
  };

  return (
    <div className="payroll-run">
      <div className="panel payroll-run-head">
        <div>
          <span className="eyebrow">Attendance to payroll</span>
          <h2>Generate the month</h2>
          <p>
            Absent days, late arrivals and approved unpaid leave are read from the staff registers for
            {` ${monthLabel(month)}`}. Each salary is worked out the same way the school server will, so
            what you see here is what gets paid.
          </p>
        </div>
        <div className="payroll-run-actions">
          <button type="button" className="secondary-button" onClick={() => void prepare()} disabled={loading || paying}>
            {loading ? <Loader2 size={15} className="auth-spinner" /> : <RefreshCw size={15} />} {rows ? 'Recalculate' : 'Prepare month'}
          </button>
          <button type="button" className="primary-button" onClick={() => void payAll()} disabled={loading || paying || outstanding.length === 0}>
            {paying ? <Loader2 size={15} className="auth-spinner" /> : <Sparkles size={15} />}
            {paying ? `Paying ${progress + 1} of ${outstanding.length}…` : `Pay all ${outstanding.length || ''}`}
          </button>
        </div>
      </div>

      {rows && (
        <>
          <div className="payroll-run-stats">
            <div className="payroll-stat"><CalendarClock size={18} /><strong>{prepared.length}</strong><span>Salaries ready</span></div>
            <div className="payroll-stat"><Banknote size={18} /><strong>{<Money value={money(totals.gross)} />}</strong><span>Gross for the month</span></div>
            <div className="payroll-stat"><CalendarClock size={18} /><strong>{<Money value={money(totals.deductions)} />}</strong><span>Deductions</span></div>
            <div className="payroll-stat wide"><Banknote size={18} /><strong>{<Money value={money(totals.net)} />}</strong><span>Net still to pay</span></div>
          </div>

          {noPackage.length > 0 && (
            <p className="payroll-run-warning">
              <TriangleAlert size={15} />
              {noPackage.length} {noPackage.length === 1 ? 'staff member has' : 'staff members have'} no pay package and
              {noPackage.length === 1 ? ' was' : ' were'} left out: {noPackage.map((row) => row.staffName).join(', ')}.
            </p>
          )}

          {failures.length > 0 && (
            <div className="payroll-run-failures">
              <strong>{failures.length} could not be paid</strong>
              <ul>{failures.map((line) => <li key={line}>{line}</li>)}</ul>
            </div>
          )}

          <div className="panel roster-panel">
            <div className="table-wrap">
              <table>
                <thead>
                  <tr>
                    <th>Staff member</th>
                    <th>Attendance</th>
                    <th>Days deducted</th>
                    <th>Deductions</th>
                    <th>Net salary</th>
                    <th>Status</th>
                  </tr>
                </thead>
                <tbody>
                  {prepared.map((entry) => (
                    <tr key={entry.row.staffUserId} className={entry.row.alreadyPaid ? 'payroll-row-paid' : ''}>
                      <td>
                        <div className="payroll-name">
                          <strong>{entry.row.staffName}</strong>
                          <small>{ROLE_LABELS[entry.row.staffRole] ?? entry.row.staffRole}</small>
                        </div>
                      </td>
                      <td>
                        <div className="payroll-inline">
                          <strong>{entry.row.attendancePresent} present</strong>
                          <small>
                            {entry.row.attendanceAbsent} absent · {entry.row.attendanceLate} late · {entry.row.attendanceLeave} on leave
                            {entry.row.unpaidLeaveDays > 0 ? ` · ${entry.row.unpaidLeaveDays} unpaid` : ''}
                          </small>
                        </div>
                      </td>
                      <td className="muted-cell">
                        {entry.absentDays} absent day{entry.absentDays === 1 ? '' : 's'}
                        {entry.lateDays > 0 ? ` · ${entry.lateDays} late` : ''}
                      </td>
                      <td>
                        <div className="payroll-inline">
                          <strong>{<Money value={money(entry.totalDeductions)} />}</strong>
                          <small>
                            absent {<Money value={money(entry.absentDeduction)} />} · late {<Money value={money(entry.lateDeduction)} />}
                            {entry.pfDeduction > 0 ? ` · PF ${money(entry.pfDeduction)}` : ''}
                            {entry.advance > 0 ? ` · advance ${money(entry.advance)}` : ''}
                          </small>
                        </div>
                      </td>
                      <td><strong className="payroll-net">{<Money value={money(entry.net)} />}</strong></td>
                      <td>
                        {entry.row.alreadyPaid
                          ? <span className="status-pill"><BadgeCheck size={13} /> Paid</span>
                          : <span className="status-pill payroll-run-due"><CheckCircle2 size={13} /> Ready</span>}
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
              {prepared.length === 0 && (
                <div className="empty-state large">
                  No staff member has a pay package yet, so there is nothing to prepare. Set up pay packages first.
                </div>
              )}
            </div>
          </div>
        </>
      )}
    </div>
  );
}
