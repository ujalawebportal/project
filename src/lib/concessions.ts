import { supabase } from '@/lib/supabase';
import { logAuditEvent } from '@/lib/auditLog';

// A fee concession is the one approval the school applies to a student's bill, so the
// decision and the reason live here rather than in each screen that offers it — the fee
// reports, the concession panel and the approval centre all record the same way.
export async function decideConcession(input: {
  studentId: string;
  studentName: string;
  decision: 'approved' | 'rejected';
  approverName: string;
  reason?: string;
}): Promise<{ error: string | null }> {
  try {
    const reason = input.reason?.trim() ?? '';
    const { error } = await supabase.rpc('set_concession_approval', {
      p_student_id: input.studentId,
      p_status: input.decision,
      p_approver_name: input.approverName,
      p_rejection_reason: reason ? reason : null,
    });
    if (error) return { error: error.message };

    await logAuditEvent({
      action: input.decision === 'approved' ? 'concession_approved' : 'concession_rejected',
      category: 'approvals',
      entityType: 'student',
      entityId: input.studentId,
      entityLabel: input.studentName,
      studentId: input.studentId,
      details: {
        decision: input.decision,
        approver: input.approverName,
        reason: reason || null,
      },
    });
    return { error: null };
  } catch {
    return { error: 'Could not reach the school server. Try again.' };
  }
}
