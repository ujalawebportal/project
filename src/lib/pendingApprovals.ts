import { supabase } from '@/lib/supabase';

// Everything waiting for the principal's decision, gathered in one place. The six queues are
// read in a single call so the screen and the dashboard summary agree on the numbers, and
// each decision is handed to the database function that already backs that queue — the same
// one the module's own screen uses, so an approval made here behaves exactly the same there.

export type PendingApprovalCounts = {
  concessions: number;
  gate_passes: number;
  live_classes: number;
  gallery: number;
  withdrawals: number;
  certificates: number;
  meetings: number;
  total: number;
};

export const EMPTY_APPROVAL_COUNTS: PendingApprovalCounts = {
  concessions: 0, gate_passes: 0, live_classes: 0, gallery: 0, withdrawals: 0, certificates: 0, meetings: 0, total: 0,
};

export type PendingConcession = {
  id: string;
  student_name: string;
  class_name: string | null;
  section_name: string | null;
  admission_number: string | null;
  category: string | null;
  fee_concession_percentage: number | null;
  fee_concession_amount: number | null;
  fee_balance: number | null;
  requested_at: string | null;
};

export type PendingGatePass = {
  id: string;
  student_id: string | null;
  student_name: string | null;
  class_name: string | null;
  section_name: string | null;
  gate_pass_id: string | null;
  leave_date: string | null;
  exit_time: string | null;
  reason: string | null;
  request_mode: string | null;
  requested_at: string | null;
};

export type PendingLiveClass = {
  id: string;
  class_name: string;
  section_name: string;
  subject_name: string;
  lesson_topic: string;
  teacher_name: string;
  class_date: string | null;
  start_time: string | null;
  duration_minutes: number | null;
  mode: string | null;
  requested_at: string | null;
};

export type PendingGalleryItem = {
  id: string;
  target_type: string;
  student_id: string | null;
  student_name: string | null;
  class_name: string;
  section_name: string;
  title: string;
  media_type: string;
  has_media: boolean;
  uploader_name: string | null;
  uploader_role: string | null;
  requested_at: string | null;
};

export type PendingWithdrawal = {
  id: string;
  student_name: string;
  class_name: string | null;
  section_name: string | null;
  admission_number: string | null;
  leaving_status: string | null;
  leaving_date: string | null;
  leaving_reason: string | null;
  leaving_certificate_number: string | null;
  slc_serial_number: string | null;
  fee_balance: number | null;
  requested_at: string | null;
};

export type PendingCertificate = {
  id: string;
  student_id: string | null;
  student_name: string | null;
  class_name: string | null;
  section_name: string | null;
  admission_number: string | null;
  certificate_type: string;
  certificate_number: string | null;
  title: string | null;
  issued_on: string | null;
  issued_by: string | null;
  requested_at: string | null;
};

export type PendingMeeting = {
  id: string;
  title: string;
  meeting_date: string;
  start_time: string;
  mode: string;
  created_by_name: string;
  requested_at: string | null;
};

export type PendingApprovals = {
  counts: PendingApprovalCounts;
  total: number;
  concessions: PendingConcession[];
  gate_passes: PendingGatePass[];
  live_classes: PendingLiveClass[];
  gallery: PendingGalleryItem[];
  withdrawals: PendingWithdrawal[];
  certificates: PendingCertificate[];
  meetings: PendingMeeting[];
};

export const EMPTY_PENDING_APPROVALS: PendingApprovals = {
  counts: EMPTY_APPROVAL_COUNTS,
  total: 0,
  concessions: [], gate_passes: [], live_classes: [], gallery: [], withdrawals: [], certificates: [], meetings: [],
};

const list = <T,>(value: unknown): T[] => (Array.isArray(value) ? (value as T[]) : []);

export async function fetchPendingApprovals(): Promise<{ data: PendingApprovals; error: string | null }> {
  try {
    const { data, error } = await supabase.rpc('fetch_pending_approvals');
    if (error) return { data: EMPTY_PENDING_APPROVALS, error: 'The approval list could not be loaded.' };
    const payload = (data ?? {}) as Partial<PendingApprovals> & { error?: string };
    if (payload.error === 'not_admin') return { data: EMPTY_PENDING_APPROVALS, error: 'Only an administrator can review approvals.' };
    const counts = { ...EMPTY_APPROVAL_COUNTS, ...(payload.counts ?? {}) };
    return {
      data: {
        counts,
        total: Number(payload.total ?? 0),
        concessions: list<PendingConcession>(payload.concessions),
        gate_passes: list<PendingGatePass>(payload.gate_passes),
        live_classes: list<PendingLiveClass>(payload.live_classes),
        gallery: list<PendingGalleryItem>(payload.gallery),
        withdrawals: list<PendingWithdrawal>(payload.withdrawals),
        certificates: list<PendingCertificate>(payload.certificates),
        meetings: list<PendingMeeting>(payload.meetings),
      },
      error: null,
    };
  } catch {
    return { data: EMPTY_PENDING_APPROVALS, error: 'The approval list could not be loaded. Check your connection and try again.' };
  }
}

// The dashboard summary needs the numbers only, so it asks for the numbers only.
export async function fetchPendingApprovalCounts(): Promise<PendingApprovalCounts> {
  try {
    const { data, error } = await supabase.rpc('fetch_pending_approval_counts');
    if (error) return EMPTY_APPROVAL_COUNTS;
    const payload = (data ?? {}) as Partial<PendingApprovalCounts> & { error?: string };
    if (payload.error) return EMPTY_APPROVAL_COUNTS;
    return { ...EMPTY_APPROVAL_COUNTS, ...payload };
  } catch {
    return EMPTY_APPROVAL_COUNTS;
  }
}

// ---------------------------------------------------------------------------
// Decisions. Each one calls the function that owns that queue in the database.
// ---------------------------------------------------------------------------

export async function decideConcession(
  studentId: string,
  decision: 'approved' | 'rejected',
  approverName: string,
  reason?: string,
): Promise<{ error: string | null }> {
  try {
    const { error } = await supabase.rpc('set_concession_approval', {
      p_student_id: studentId,
      p_status: decision,
      p_approver_name: approverName,
      p_rejection_reason: reason?.trim() ? reason.trim() : null,
    });
    if (error) return { error: error.message };
    return { error: null };
  } catch {
    return { error: 'Could not reach the school server. Try again.' };
  }
}

export async function decideGatePass(leaveId: string, decision: 'approved' | 'rejected'): Promise<{ error: string | null }> {
  try {
    const { error } = decision === 'approved'
      ? await supabase.rpc('approve_half_day_leave', { p_leave_id: leaveId })
      : await supabase.rpc('admin_reject_gate_pass', { p_leave_id: leaveId });
    if (error) return { error: error.message };
    return { error: null };
  } catch {
    return { error: 'Could not reach the school server. Try again.' };
  }
}

export async function decideLiveClass(classId: string, decision: 'approved' | 'rejected', remarks = ''): Promise<{ parentNotices: number; error: string | null }> {
  try {
    const { data, error } = await supabase.rpc('review_live_class', {
      p_class_id: classId,
      p_decision: decision,
      p_remarks: remarks.trim() ? remarks.trim() : null,
    });
    if (error) return { parentNotices: 0, error: error.message };
    const payload = (data ?? {}) as { parent_notices?: number };
    return { parentNotices: Number(payload.parent_notices) || 0, error: null };
  } catch {
    return { parentNotices: 0, error: 'The decision could not be saved.' };
  }
}

export async function decideGalleryItem(mediaId: string, decision: 'approved' | 'rejected'): Promise<{ parentNotices: number; error: string | null }> {
  try {
    const { data, error } = await supabase.rpc('review_gallery_media', { p_media_id: mediaId, p_decision: decision });
    if (error) return { parentNotices: 0, error: error.message };
    const payload = (data ?? {}) as { parent_notices?: number };
    return { parentNotices: Number(payload.parent_notices) || 0, error: null };
  } catch {
    return { parentNotices: 0, error: 'The decision could not be saved.' };
  }
}

export async function decideCertificate(certificateId: string, decision: 'approved' | 'rejected'): Promise<{ error: string | null }> {
  try {
    const { error } = decision === 'approved'
      ? await supabase.rpc('admin_decide_student_certificate', { p_id: certificateId, p_decision: 'approve' })
      : await supabase.rpc('admin_reject_certificate', { p_id: certificateId });
    if (error) return { error: error.message };
    return { error: null };
  } catch {
    return { error: 'Could not reach the school server. Try again.' };
  }
}

export async function decideMeeting(meetingId: string, decision: 'approved' | 'rejected'): Promise<{ error: string | null }> {
  try {
    const { data, error } = await supabase.rpc(
      decision === 'approved' ? 'approve_staff_meeting' : 'reject_staff_meeting',
      { p_id: meetingId },
    );
    if (error) return { error: error.message };
    const payload = (data ?? {}) as { error?: string };
    return { error: payload.error ?? null };
  } catch {
    return { error: 'Could not reach the school server. Try again.' };
  }
}

// A leaving record is not a request that can be turned down: the SLC number is already
// issued and printed on the family's papers. Confirming records that an administrator has
// reviewed it; sending it back puts the student on the active roll again and clears the
// leaving record, which is the only way to undo it.
export async function confirmWithdrawal(studentId: string, note: string): Promise<{ error: string | null; message?: string }> {
  try {
    const { data, error } = await supabase.rpc('admin_confirm_withdrawal', {
      p_student_id: studentId,
      p_note: note.trim() ? note.trim() : null,
    });
    if (error) return { error: error.message };
    const payload = (data ?? {}) as { error?: string; student_name?: string };
    if (payload.error) return { error: payload.error };
    return { error: null, message: payload.student_name ? `Leaving record for ${payload.student_name} confirmed.` : 'Leaving record confirmed.' };
  } catch {
    return { error: 'Could not reach the school server. Try again.' };
  }
}
