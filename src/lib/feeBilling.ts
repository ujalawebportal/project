import { supabase } from '@/lib/supabase';
import { monthLabel, type FeeHeads } from '@/lib/fees';

// The school-wide billing rules an administrator sets in Fee Structure: which day of the
// month fees fall due, and what happens to a fee that is still unpaid after that day.
export type LateFineMode = 'fixed' | 'per_day';

export type FeeBillingSettings = {
  due_day: number;
  late_fine_mode: LateFineMode;
  late_fine_amount: number;
  late_fine_grace_days: number;
  late_fine_max: number;
};

export const DEFAULT_BILLING_SETTINGS: FeeBillingSettings = {
  due_day: 10,
  late_fine_mode: 'fixed',
  late_fine_amount: 0,
  late_fine_grace_days: 0,
  late_fine_max: 0,
};

// One line of the monthly run: what a student will be billed for the chosen month, with
// the concession, the brother/sister discount and any carried-forward arrears already
// worked out by the database.
export type MonthlyVoucherRow = {
  student_id: string;
  student_name: string;
  admission_number: string | null;
  class_name: string | null;
  section_name: string | null;
  has_structure: boolean;
  tuition_fee: number;
  admission_misc: number;
  exam_lab: number;
  transport: number;
  concession: number;
  sibling_discount: number;
  arrears: number;
  late_fine: number;
  total: number;
  existing: boolean;
  existing_status: string | null;
  existing_total: number | null;
};

export type MonthlyVoucherPreview = {
  month: string;
  due_date: string;
  rows: MonthlyVoucherRow[];
  counts: { students: number; missing_structure: number };
  totals: { arrears: number; billed: number; late_fine: number };
};

export type MonthlyGenerationResult = {
  month: string;
  due_date: string;
  created: number;
  refreshed: number;
  skipped_paid: number;
  skipped_no_structure: number;
  total_billed: number;
  total_arrears: number;
  total_late_fines: number;
  total_advance_applied: number;
};

export type LateFineResult = {
  month: string;
  as_of: string;
  vouchers_changed: number;
  amount_added: number;
  fines_standing: number;
};

// The database answers a refused action with a short code rather than throwing, so the
// screen can say what went wrong in words the office understands.
const REASON_TEXT: Record<string, string> = {
  not_authorized: 'You do not have permission to use this fee tool.',
  not_admin: 'Only an administrator can change these settings.',
  bad_month: 'That fee month is not valid. Pick a month and try again.',
  bad_due_day: 'The due date must be a day between 1 and 28.',
  bad_mode: 'Choose either a fixed fine or a per-day fine.',
  amount_too_large: 'That fine amount is larger than this form accepts.',
  bad_grace: 'The grace period cannot be longer than 365 days.',
};

export function billingErrorText(code: string | undefined, fallback: string): string {
  if (!code) return fallback;
  return REASON_TEXT[code] ?? fallback;
}

const num = (value: unknown): number => {
  const parsed = Number(value);
  return Number.isFinite(parsed) ? parsed : 0;
};

const toRow = (raw: Record<string, unknown>): MonthlyVoucherRow => ({
  student_id: String(raw.student_id ?? ''),
  student_name: String(raw.student_name ?? 'Unknown student'),
  admission_number: (raw.admission_number as string | null) ?? null,
  class_name: (raw.class_name as string | null) ?? null,
  section_name: (raw.section_name as string | null) ?? null,
  has_structure: raw.has_structure === true,
  tuition_fee: num(raw.tuition_fee),
  admission_misc: num(raw.admission_misc),
  exam_lab: num(raw.exam_lab),
  transport: num(raw.transport),
  concession: num(raw.concession),
  sibling_discount: num(raw.sibling_discount),
  arrears: num(raw.arrears),
  late_fine: num(raw.late_fine),
  total: num(raw.total),
  existing: raw.existing === true,
  existing_status: (raw.existing_status as string | null) ?? null,
  existing_total: raw.existing_total === null || raw.existing_total === undefined ? null : num(raw.existing_total),
});

export async function fetchFeeBillingSettings(): Promise<{ settings: FeeBillingSettings; error: string | null }> {
  try {
    const { data, error } = await supabase
      .from('school_fee_settings')
      .select('due_day, late_fine_mode, late_fine_amount, late_fine_grace_days, late_fine_max')
      .eq('id', 1)
      .maybeSingle();
    if (error || !data) return { settings: DEFAULT_BILLING_SETTINGS, error: null };
    const mode = data.late_fine_mode === 'per_day' ? 'per_day' : 'fixed';
    return {
      settings: {
        due_day: num(data.due_day) || DEFAULT_BILLING_SETTINGS.due_day,
        late_fine_mode: mode,
        late_fine_amount: num(data.late_fine_amount),
        late_fine_grace_days: num(data.late_fine_grace_days),
        late_fine_max: num(data.late_fine_max),
      },
      error: null,
    };
  } catch {
    return { settings: DEFAULT_BILLING_SETTINGS, error: null };
  }
}

// Administrator only. The database is the one that decides whether the caller may write,
// so a refused save comes back as a readable reason rather than a silent failure.
export async function saveFeeBillingSettings(settings: FeeBillingSettings): Promise<string | null> {
  try {
    const { data, error } = await supabase.rpc('save_fee_billing_settings', {
      p_due_day: Math.round(settings.due_day),
      p_late_fine_mode: settings.late_fine_mode,
      p_late_fine_amount: settings.late_fine_amount,
      p_late_fine_grace_days: Math.round(settings.late_fine_grace_days),
      p_late_fine_max: settings.late_fine_max,
    });
    if (error) return 'The fee settings could not be saved. Please try again.';
    const payload = data as { error?: string } | null;
    if (payload?.error) return billingErrorText(payload.error, 'The fee settings could not be saved.');
    return null;
  } catch {
    return 'The fee settings could not be saved. Check your connection and try again.';
  }
}

export async function fetchMonthlyVoucherPreview(
  month: string,
  dueDate: string | null,
  className: string | null,
  sectionName: string | null,
): Promise<{ preview: MonthlyVoucherPreview | null; error: string | null }> {
  try {
    const { data, error } = await supabase.rpc('fee_monthly_voucher_preview', {
      p_month: month,
      p_due_date: dueDate,
      p_class_name: className,
      p_section_name: sectionName,
    });
    if (error) return { preview: null, error: 'The monthly run could not be worked out. Please try again.' };
    const payload = data as Record<string, unknown> | null;
    if (!payload || payload.error) {
      return { preview: null, error: billingErrorText(payload?.error as string | undefined, 'The monthly run could not be worked out.') };
    }
    const counts = (payload.counts ?? {}) as Record<string, unknown>;
    const totals = (payload.totals ?? {}) as Record<string, unknown>;
    const rows = Array.isArray(payload.rows) ? payload.rows as Record<string, unknown>[] : [];
    return {
      preview: {
        month: String(payload.month ?? month),
        due_date: String(payload.due_date ?? ''),
        rows: rows.map(toRow),
        counts: { students: num(counts.students), missing_structure: num(counts.missing_structure) },
        totals: { arrears: num(totals.arrears), billed: num(totals.billed), late_fine: num(totals.late_fine) },
      },
      error: null,
    };
  } catch {
    return { preview: null, error: 'The monthly run could not be worked out. Check your connection and try again.' };
  }
}

export async function generateMonthlyVouchers(input: {
  month: string;
  dueDate: string | null;
  className: string | null;
  sectionName: string | null;
  includeFines: boolean;
}): Promise<{ result: MonthlyGenerationResult | null; error: string | null }> {
  try {
    const { data, error } = await supabase.rpc('generate_monthly_fee_vouchers', {
      p_month: input.month,
      p_due_date: input.dueDate,
      p_class_name: input.className,
      p_section_name: input.sectionName,
      p_include_fines: input.includeFines,
    });
    if (error) return { result: null, error: 'The monthly vouchers could not be generated. Please try again.' };
    const payload = data as Record<string, unknown> | null;
    if (!payload || payload.error) {
      return { result: null, error: billingErrorText(payload?.error as string | undefined, 'The monthly vouchers could not be generated.') };
    }
    return {
      result: {
        month: String(payload.month ?? input.month),
        due_date: String(payload.due_date ?? ''),
        created: num(payload.created),
        refreshed: num(payload.refreshed),
        skipped_paid: num(payload.skipped_paid),
        skipped_no_structure: num(payload.skipped_no_structure),
        total_billed: num(payload.total_billed),
        total_arrears: num(payload.total_arrears),
        total_late_fines: num(payload.total_late_fines),
        total_advance_applied: num(payload.total_advance_applied),
      },
      error: null,
    };
  } catch {
    return { result: null, error: 'The monthly vouchers could not be generated. Check your connection and try again.' };
  }
}

export async function applyLateFeeFines(month: string, asOf: string | null): Promise<{ result: LateFineResult | null; error: string | null }> {
  try {
    const { data, error } = await supabase.rpc('apply_late_fee_fines', {
      p_month: month,
      p_as_of: asOf,
    });
    if (error) return { result: null, error: 'The late fines could not be applied. Please try again.' };
    const payload = data as Record<string, unknown> | null;
    if (!payload || payload.error) {
      return { result: null, error: billingErrorText(payload?.error as string | undefined, 'The late fines could not be applied.') };
    }
    return {
      result: {
        month: String(payload.month ?? month),
        as_of: String(payload.as_of ?? ''),
        vouchers_changed: num(payload.vouchers_changed),
        amount_added: num(payload.amount_added),
        fines_standing: num(payload.fines_standing),
      },
      error: null,
    };
  } catch {
    return { result: null, error: 'The late fines could not be applied. Check your connection and try again.' };
  }
}

// The due date for a fee month, from the saved due day. The database works this out the
// same way, so the screen and the stored voucher always agree.
export function dueDateForMonth(month: string, dueDay: number): string {
  const day = Math.min(Math.max(Math.round(dueDay) || 10, 1), 28);
  const [year, monthPart] = month.split('-').map((part) => Number(part));
  if (!Number.isFinite(year) || !Number.isFinite(monthPart)) return '';
  return `${String(year).padStart(4, '0')}-${String(monthPart).padStart(2, '0')}-${String(day).padStart(2, '0')}`;
}

// A plain description of the saved fine rule, used under the settings form and on the
// monthly run so nobody has to guess what will happen after the due date.
export function lateFineRuleText(settings: FeeBillingSettings): string {
  const amount = Math.round(Number(settings.late_fine_amount ?? 0)).toLocaleString();
  if (!settings.late_fine_amount || settings.late_fine_amount <= 0) {
    return 'No late fine is charged. A fee paid after the due date costs the family nothing extra.';
  }
  const parts = settings.late_fine_mode === 'per_day'
    ? [`Rs ${amount} for every day the fee stays unpaid`]
    : [`a flat Rs ${amount} once the due date passes`];
  if (settings.late_fine_grace_days > 0) {
    parts.push(`counting only after ${settings.late_fine_grace_days} extra day${settings.late_fine_grace_days === 1 ? '' : 's'} of grace`);
  }
  if (settings.late_fine_mode === 'per_day' && settings.late_fine_max > 0) {
    parts.push(`capped at Rs ${Math.round(settings.late_fine_max).toLocaleString()} however long it stays unpaid`);
  }
  return `A fee still unpaid after the due date is charged ${parts.join(', ')}.`;
}

// The heads a monthly row adds up to, so the print sheet and the on-screen table share one
// set of figures with the rest of the fee screens.
export function monthlyRowHeads(row: MonthlyVoucherRow): FeeHeads {
  return {
    tuition_fee: row.tuition_fee,
    admission_misc: row.admission_misc,
    exam_lab: row.exam_lab,
    transport: row.transport,
    arrears: row.arrears,
    concession: row.concession + row.sibling_discount,
    late_fine: row.late_fine,
  };
}

export const monthlyRunLabel = (month: string) => monthLabel(month);
