import { supabase } from '@/lib/supabase';

// The Student / Parent portal reads through four narrow database functions rather than
// straight off the tables. Each one decides server-side whether the signed-in account is
// allowed to see the student it was asked about, and hands back only the columns the
// portal may display — so a family can never reach another family's rows, and the fields
// the portal must not show (admission number, date of birth, B-Form and CNIC numbers, the
// submitted document list) are not even sent to the browser.

export type PortalStudent = {
  id: string;
  full_name: string;
  fathers_name: string | null;
  class_name: string;
  section_name: string;
  roll_number: string | null;
  guardian_phone: string | null;
  guardian_name: string | null;
  photo_url: string | null;
  status: string;
  fee_balance: number;
  advance_balance: number;
  concession_approval_status: 'pending' | 'approved' | 'rejected' | null;
  concession_approved_by: string | null;
  concession_approved_at: string | null;
  fee_concession_category: string | null;
};

export type PortalPayment = {
  id: string;
  receipt_number: string;
  amount: number;
  method: string;
  payment_date: string;
  remarks: string | null;
  balance_after: number | null;
  voided: boolean;
  challan_number: string | null;
  received_by_name: string | null;
  received_by_role: string | null;
  advance_credited: number;
  advance_applied: number;
};

export type PortalExamCycle = {
  id: string;
  name: string;
  period_start: string | null;
  period_end: string | null;
};

export type PortalDateSheetRow = {
  id: string;
  exam_type_id: string;
  class_name: string;
  exam_date: string;
  weekday: string | null;
  subject_name: string;
  start_time: string | null;
  end_time: string | null;
  room_number: string | null;
};

export type PortalMark = {
  id: string;
  exam_type_id: string;
  subject_name: string | null;
  max_marks: number | null;
  pass_marks: number | null;
  obtained_marks: number | null;
  paper_a_marks: number | null;
  paper_b_marks: number | null;
  is_absent: boolean;
  grade: string | null;
};

export type PortalExamsPayload = {
  blocked: boolean;
  due_amount: number;
  exams: PortalExamCycle[];
  datesheet: PortalDateSheetRow[];
  results: PortalMark[];
};

export type PortalTimetableEntry = {
  id: string;
  class_name: string;
  section_name: string | null;
  day_of_week: number;
  period: number;
  subject: string | null;
  teacher_name: string | null;
  start_time: string | null;
  end_time: string | null;
  room: string | null;
};

export type PortalEvent = {
  id: string;
  title: string;
  event_date: string;
  end_date: string | null;
  location: string | null;
  description: string | null;
  event_type: string | null;
  status: string | null;
};

export type PortalHoliday = {
  id: string;
  day_date: string;
  end_date: string | null;
  day_type: string;
  title: string;
  notes: string | null;
};

export type PortalAnnouncement = {
  id: string;
  title: string;
  body: string;
  audience: string | null;
  priority: string | null;
  start_date: string | null;
  end_date: string | null;
};

export type PortalUtilityPayload = {
  timetable: PortalTimetableEntry[];
  events: PortalEvent[];
  holidays: PortalHoliday[];
  announcements: PortalAnnouncement[];
};

// The eight sections of the Student / Parent portal. The sidebar is built from this list
// and nothing else, so the office screens are not merely hidden for a family — they are
// not part of the portal at all. Any other value falls back to the dashboard, so a stale
// link or a word to the assistant cannot open an office screen for a family.
export type PortalView =
  | 'dashboard'
  | 'attendance'
  | 'fees'
  | 'homework'
  | 'liveclasses'
  | 'gallery'
  | 'exams'
  | 'utility'
  | 'booklist'
  | 'ptm'
  | 'behavior';

const PORTAL_VIEWS: PortalView[] = [
  'dashboard', 'attendance', 'fees', 'homework',
  'liveclasses', 'gallery', 'exams', 'utility',
  'booklist', 'ptm', 'behavior',
];

export const asPortalView = (value: string): PortalView =>
  (PORTAL_VIEWS as string[]).includes(value) ? (value as PortalView) : 'dashboard';

// Mirrors the register's own record shape, because the shared attendance helpers work on it.
export type PortalAttendanceRecord = { student_id: string; attendance_date: string; status: string };

export type PortalGatePass = {
  id: string;
  gate_pass_id: string | null;
  leave_date: string;
  exit_time: string | null;
  reason: string | null;
  approved_by: string | null;
  approval_status: string | null;
};

const UNREACHABLE = 'Could not reach the school server. Check your connection and try again.';

function readPayload<T>(data: unknown): { payload: T | null; error: string | null } {
  const row = (data ?? null) as (T & { error?: string }) | null;
  if (!row) return { payload: null, error: 'The record could not be loaded.' };
  if (row.error === 'not_linked') return { payload: null, error: 'This record is not linked to your account.' };
  if (row.error === 'not_signed_in') return { payload: null, error: 'Please sign in again to view this.' };
  return { payload: row, error: null };
}

export async function fetchMyPortalStudents(): Promise<{ students: PortalStudent[]; error: string | null }> {
  try {
    const { data, error } = await supabase.rpc('portal_my_students');
    if (error) return { students: [], error: UNREACHABLE };
    const row = (data ?? null) as { students?: PortalStudent[]; error?: string } | null;
    return { students: row?.students ?? [], error: null };
  } catch {
    return { students: [], error: UNREACHABLE };
  }
}

export async function fetchPortalPayments(studentId: string): Promise<{ payments: PortalPayment[]; error: string | null }> {
  try {
    const { data, error } = await supabase.rpc('portal_fee_payments', { p_student_id: studentId });
    if (error) return { payments: [], error: UNREACHABLE };
    const { payload, error: readError } = readPayload<{ payments: PortalPayment[] }>(data);
    if (readError) return { payments: [], error: readError };
    return { payments: payload?.payments ?? [], error: null };
  } catch {
    return { payments: [], error: UNREACHABLE };
  }
}

export async function fetchPortalExams(studentId: string): Promise<{ payload: PortalExamsPayload | null; error: string | null }> {
  try {
    const { data, error } = await supabase.rpc('portal_exams', { p_student_id: studentId });
    if (error) return { payload: null, error: UNREACHABLE };
    return readPayload<PortalExamsPayload>(data);
  } catch {
    return { payload: null, error: UNREACHABLE };
  }
}

export async function fetchPortalUtility(className: string, sectionName: string): Promise<{ payload: PortalUtilityPayload | null; error: string | null }> {
  try {
    const { data, error } = await supabase.rpc('portal_utility', {
      p_class_name: className,
      p_section_name: sectionName,
    });
    if (error) return { payload: null, error: UNREACHABLE };
    return readPayload<PortalUtilityPayload>(data);
  } catch {
    return { payload: null, error: UNREACHABLE };
  }
}

// Attendance rows are already readable by the family through the table's own policy, so
// this one needs no function — the row level security does the scoping.
export async function fetchPortalAttendance(studentId: string): Promise<{ records: PortalAttendanceRecord[]; error: string | null }> {
  try {
    const { data, error } = await supabase
      .from('school_attendance')
      .select('student_id, attendance_date, status')
      .eq('student_id', studentId)
      .order('attendance_date', { ascending: false })
      .limit(400);
    if (error) return { records: [], error: UNREACHABLE };
    return { records: (data ?? []) as PortalAttendanceRecord[], error: null };
  } catch {
    return { records: [], error: UNREACHABLE };
  }
}

export async function fetchPortalGatePasses(studentId: string): Promise<{ passes: PortalGatePass[]; error: string | null }> {
  try {
    const { data, error } = await supabase
      .from('school_half_day_leaves')
      .select('id, gate_pass_id, leave_date, exit_time, reason, approved_by, approval_status')
      .eq('student_id', studentId)
      .order('leave_date', { ascending: false })
      .limit(100);
    if (error) return { passes: [], error: UNREACHABLE };
    return { passes: (data ?? []) as PortalGatePass[], error: null };
  } catch {
    return { passes: [], error: UNREACHABLE };
  }
}
