import { supabase } from '@/lib/supabase';
import { fetchExerciseTasks } from '@/lib/exerciseSubmissions';

export type DiaryEntryType = 'classwork' | 'homework' | 'test';

export type TeacherDiaryEntry = {
  id: string;
  entry_date: string;
  period_no: number;
  class_name: string;
  section_name: string | null;
  subject: string;
  entry_type: DiaryEntryType;
  lesson_description: string;
  created_by: string;
  created_by_name: string;
  created_at: string;
  updated_at: string;
};

export type CopyAudit = {
  id: string;
  diary_id: string;
  student_id: string;
  student_name: string;
  copy_status: 'matched' | 'mismatch_incomplete';
  remarks: string;
  outcome: 'praise' | 'warning' | 'fine';
  stars: number | null;
  fine_amount: number | null;
  fined: boolean;
  audited_by: string;
  audited_by_name: string;
  audited_at: string;
};

export type CopyInspection = {
  id: string;
  inspection_date: string;
  class_name: string;
  section_name: string | null;
  subject: string;
  teacher_id: string | null;
  teacher_name: string;
  students_checked: string;
  students_notified: number;
  check_regular_sign: boolean;
  check_mistakes_corrected: boolean;
  check_index_dates: boolean;
  check_neatness: boolean;
  outcome: CopyAudit['outcome'];
  stars: number | null;
  fine_amount: number | null;
  fined: boolean;
  notify_parent: boolean;
  remarks: string;
  inspected_by: string;
  inspected_by_name: string;
  created_at: string;
};

export type InspectionDraft = {
  inspectionDate: string;
  className: string;
  sectionName: string;
  subject: string;
  teacherId: string;
  teacherName: string;
  studentsChecked: string;
  checkRegularSign: boolean;
  checkMistakesCorrected: boolean;
  checkIndexDates: boolean;
  checkNeatness: boolean;
  outcome: CopyAudit['outcome'];
  stars: number;
  fineOn: boolean;
  fineAmount: number;
  notifyParent: boolean;
  remarks: string;
};

export type PerformanceRow = {
  staffUserId: string;
  staffName: string;
  stars: number;
  warnings: number;
  praises: number;
  fines: number;
  fineTotal: number;
  audits: number;
  inspections: number;
};

export const DIARY_TYPE_LABELS: Record<DiaryEntryType, string> = {
  classwork: 'Classwork',
  homework: 'Homework',
  test: 'Test',
};

export const COPY_STATUS_LABELS: Record<CopyAudit['copy_status'], string> = {
  matched: 'Matched',
  mismatch_incomplete: 'Mismatch / Incomplete',
};

export const OUTCOME_LABELS: Record<CopyAudit['outcome'], string> = {
  praise: 'Praise / Appreciation',
  warning: 'Warning',
  fine: 'Optional Fine',
};

export const todayKey = () => new Date().toISOString().slice(0, 10);

export async function fetchDiaryEntries(params: { date?: string; teacherId?: string } = {}): Promise<{ entries: TeacherDiaryEntry[]; error: string | null }> {
  try {
    let query = supabase
      .from('school_teacher_diary')
      .select('id, entry_date, period_no, class_name, section_name, subject, entry_type, lesson_description, created_by, created_by_name, created_at, updated_at')
      .order('entry_date', { ascending: false })
      .order('period_no', { ascending: true });
    if (params.date) query = query.eq('entry_date', params.date);
    if (params.teacherId) query = query.eq('created_by', params.teacherId);
    const { data, error } = await query.limit(500);
    if (error) return { entries: [], error: error.message };
    return { entries: (data ?? []) as TeacherDiaryEntry[], error: null };
  } catch {
    return { entries: [], error: 'Could not reach the school server.' };
  }
}

export async function fetchCopyInspections(): Promise<{ inspections: CopyInspection[]; error: string | null }> {
  try {
    const { data, error } = await supabase
      .from('school_copy_inspections')
      .select('id, inspection_date, class_name, section_name, subject, teacher_id, teacher_name, students_checked, students_notified, check_regular_sign, check_mistakes_corrected, check_index_dates, check_neatness, outcome, stars, fine_amount, fined, notify_parent, remarks, inspected_by, inspected_by_name, created_at')
      .order('inspection_date', { ascending: false })
      .limit(500);
    if (error) return { inspections: [], error: error.message };
    return { inspections: (data ?? []) as CopyInspection[], error: null };
  } catch {
    return { inspections: [], error: 'Could not reach the school server.' };
  }
}

export async function saveCopyInspection(draft: InspectionDraft): Promise<{ error: string | null }> {
  try {
    const { error } = await supabase.rpc('copy_inspection_save', {
      p_inspection_date: draft.inspectionDate,
      p_class_name: draft.className,
      p_section_name: draft.sectionName,
      p_subject: draft.subject,
      p_teacher_id: draft.teacherId || null,
      p_teacher_name: draft.teacherName,
      p_students_checked: draft.studentsChecked,
      p_check_regular_sign: draft.checkRegularSign,
      p_check_mistakes_corrected: draft.checkMistakesCorrected,
      p_check_index_dates: draft.checkIndexDates,
      p_check_neatness: draft.checkNeatness,
      p_outcome: draft.outcome,
      p_stars: draft.outcome === 'praise' ? draft.stars : null,
      p_fine_amount: draft.outcome === 'fine' && draft.fineOn ? draft.fineAmount : null,
      p_notify_parent: draft.notifyParent,
      p_remarks: draft.remarks,
    });
    if (error) return { error: error.message };
    return { error: null };
  } catch {
    return { error: 'Could not reach the school server.' };
  }
}

export async function fetchDiaryAudits(diaryIds: string[]): Promise<{ audits: CopyAudit[]; error: string | null }> {
  if (diaryIds.length === 0) return { audits: [], error: null };
  try {
    const { data, error } = await supabase
      .from('school_diary_copy_audits')
      .select('id, diary_id, student_id, student_name, copy_status, remarks, outcome, stars, fine_amount, fined, audited_by, audited_by_name, audited_at')
      .in('diary_id', diaryIds)
      .order('audited_at', { ascending: false });
    if (error) return { audits: [], error: error.message };
    return { audits: (data ?? []) as CopyAudit[], error: null };
  } catch {
    return { audits: [], error: 'Could not reach the school server.' };
  }
}

// The public performance board: every teacher's praise stars, warnings and applied fine
// totals, read from the audits and the fine ledger. Visible to every staff sign-in.
export async function fetchPerformanceBoard(): Promise<{ rows: PerformanceRow[]; error: string | null }> {
  try {
    const [profilesResult, auditsResult, finesResult, inspectionsResult, exercisesResult] = await Promise.all([
      supabase.from('user_profiles').select('id, full_name, role').eq('role', 'teacher').order('full_name'),
      supabase
        .from('school_diary_copy_audits')
        .select('id, audited_by, audited_by_name, outcome, stars, fine_amount, fined'),
      supabase
        .from('school_diary_fines')
        .select('id, staff_user_id, staff_name, amount, status'),
      supabase
        .from('school_copy_inspections')
        .select('id, teacher_id, teacher_name, outcome, stars, fine_amount, fined'),
      fetchExerciseTasks(),
    ]);
    if (auditsResult.error) return { rows: [], error: auditsResult.error.message };
    if (finesResult.error) return { rows: [], error: finesResult.error.message };
    if (inspectionsResult.error) return { rows: [], error: inspectionsResult.error.message };
    if (exercisesResult.error) return { rows: [], error: exercisesResult.error };

    // The audit rows carry the teacher's own id only through the diary entry, so the
    // board matches on the teacher's name written onto each audit, and on the fine
    // ledger's staff_user_id for the money column.
    const byName = new Map<string, PerformanceRow>();
    for (const profile of (profilesResult.data ?? []) as { id: string; full_name: string }[]) {
      byName.set(profile.full_name.toLowerCase(), {
        staffUserId: profile.id,
        staffName: profile.full_name,
        stars: 0, warnings: 0, praises: 0, fines: 0, fineTotal: 0, audits: 0, inspections: 0,
      });
    }

    const rows = new Map<string, PerformanceRow>();
    const ensure = (name: string, id?: string): PerformanceRow => {
      const key = name.trim().toLowerCase();
      let row = rows.get(key);
      if (!row) {
        row = byName.get(key) ?? {
          staffUserId: id ?? '',
          staffName: name,
          stars: 0, warnings: 0, praises: 0, fines: 0, fineTotal: 0, audits: 0, inspections: 0,
        };
        rows.set(key, row);
      }
      return row;
    };

    for (const audit of (auditsResult.data ?? []) as { audited_by: string; audited_by_name: string; outcome: string; stars: number | null; fine_amount: number | null; fined: boolean }[]) {
      if (audit.outcome !== 'praise' && audit.outcome !== 'warning' && audit.outcome !== 'fine') continue;
      const row = ensure(audit.audited_by_name || 'Unknown', audit.audited_by);
      row.audits += 1;
      if (audit.outcome === 'praise') { row.praises += 1; row.stars += audit.stars ?? 0; }
      if (audit.outcome === 'warning') row.warnings += 1;
    }
    for (const fine of (finesResult.data ?? []) as { staff_user_id: string; staff_name: string; amount: number; status: string }[]) {
      if (fine.status !== 'pending' && fine.status !== 'applied') continue;
      const row = ensure(fine.staff_name || 'Unknown', fine.staff_user_id);
      row.fines += 1;
      row.fineTotal += Number(fine.amount) || 0;
    }
    // General copy inspections feed the same board, matched on the teacher chosen on
    // the inspection form (falling back to the name written on it).
    for (const inspection of (inspectionsResult.data ?? []) as { teacher_id: string | null; teacher_name: string; outcome: string; stars: number | null; fine_amount: number | null; fined: boolean }[]) {
      if (inspection.outcome !== 'praise' && inspection.outcome !== 'warning' && inspection.outcome !== 'fine') continue;
      const row = ensure(inspection.teacher_name || 'Unknown', inspection.teacher_id ?? undefined);
      row.inspections += 1;
      if (inspection.outcome === 'praise') { row.praises += 1; row.stars += inspection.stars ?? 0; }
      if (inspection.outcome === 'warning') row.warnings += 1;
    }

    // Pre-term exercises: a missed-deadline warning or fine on a task lands here too,
    // so the board stays the single place teachers are recognised or held to account.
    for (const task of exercisesResult.tasks) {
      if (!task.warning_issued && !task.fined) continue;
      const row = ensure(task.assigned_to_name || 'Unknown', task.assigned_to);
      if (task.warning_issued) row.warnings += 1;
      if (task.fined) row.fines += 1;
    }

    const list = Array.from(rows.values());
    for (const row of list) {
      if (!row.staffUserId) {
        const match = byName.get(row.staffName.toLowerCase());
        if (match) row.staffUserId = match.staffUserId;
      }
    }
    list.sort((a, b) => a.staffName.localeCompare(b.staffName));
    return { rows: list, error: null };
  } catch {
    return { rows: [], error: 'Could not reach the school server.' };
  }
}

export type VerifyCopyResult = { error: string | null };

export async function verifyStudentCopy(params: {
  diaryId: string;
  studentId: string;
  studentName: string;
  copyStatus: CopyAudit['copy_status'];
  remarks: string;
  outcome: CopyAudit['outcome'];
  stars?: number | null;
  fineAmount?: number | null;
}): Promise<VerifyCopyResult> {
  try {
    const { error } = await supabase.rpc('diary_audit_save', {
      p_diary_id: params.diaryId,
      p_student_id: params.studentId,
      p_student_name: params.studentName,
      p_copy_status: params.copyStatus,
      p_remarks: params.remarks,
      p_outcome: params.outcome,
      p_stars: params.stars ?? null,
      p_fine_amount: params.fineAmount ?? null,
    });
    if (error) return { error: error.message };
    return { error: null };
  } catch {
    return { error: 'Could not reach the school server.' };
  }
}

export type PendingFineTotal = { total: number; error: string | null };

// The pending fine total for one staff member in one month, read straight from the fine
// ledger. The payroll engine re-reads the same rows when the salary is actually paid.
export async function fetchPendingFineTotal(staffUserId: string, month: string): Promise<PendingFineTotal> {
  try {
    const start = `${month.slice(0, 10)}`;
    const startDate = new Date(`${start}T00:00:00`);
    const endDate = new Date(startDate);
    endDate.setMonth(endDate.getMonth() + 1);
    const end = endDate.toISOString().slice(0, 10);
    const { data, error } = await supabase
      .from('school_diary_fines')
      .select('amount')
      .eq('staff_user_id', staffUserId)
      .eq('status', 'pending')
      .gte('fine_date', start)
      .lt('fine_date', end);
    if (error) return { total: 0, error: error.message };
    const total = ((data ?? []) as { amount: number }[]).reduce((sum, row) => sum + (Number(row.amount) || 0), 0);
    return { total: Math.round(total * 100) / 100, error: null };
  } catch {
    return { total: 0, error: 'Could not reach the school server.' };
  }
}
