import { supabase } from '@/lib/supabase';

export type PtmSession = {
  id: string;
  title: string;
  ptm_date: string;
  start_time: string | null;
  end_time: string | null;
  target_classes: string[] | null;
  note: string | null;
  status: 'scheduled' | 'completed' | 'cancelled';
  created_by: string | null;
  created_by_name: string | null;
  created_at: string;
};

export type PtmAttendance = {
  id: string;
  ptm_session_id: string;
  student_id: string;
  attendance_status: 'attended' | 'absent';
  remarks: string | null;
  marked_by: string | null;
  marked_by_name: string | null;
  updated_at: string;
};

const UNREACHABLE = 'Could not reach the school server. Check your connection and try again.';

export async function fetchPtmSessions(): Promise<{ sessions: PtmSession[]; error: string | null }> {
  try {
    const { data, error } = await supabase
      .from('school_ptm_sessions')
      .select('id, title, ptm_date, start_time, end_time, target_classes, note, status, created_by, created_by_name, created_at')
      .order('ptm_date', { ascending: false });
    if (error) return { sessions: [], error: UNREACHABLE };
    return { sessions: (data ?? []) as PtmSession[], error: null };
  } catch {
    return { sessions: [], error: UNREACHABLE };
  }
}

export async function createPtmSession(input: {
  title: string;
  ptm_date: string;
  start_time?: string;
  end_time?: string;
  target_classes?: string[] | null;
  note?: string;
  created_by?: string | null;
  created_by_name?: string | null;
}): Promise<{ error: string | null }> {
  try {
    const { error } = await supabase
      .from('school_ptm_sessions')
      .insert({
        title: input.title,
        ptm_date: input.ptm_date,
        start_time: input.start_time || null,
        end_time: input.end_time || null,
        target_classes: input.target_classes ?? null,
        note: input.note || null,
        created_by: input.created_by ?? null,
        created_by_name: input.created_by_name ?? null,
      });
    if (error) return { error: error.message || UNREACHABLE };
    return { error: null };
  } catch {
    return { error: UNREACHABLE };
  }
}

export async function updatePtmSessionStatus(id: string, status: 'scheduled' | 'completed' | 'cancelled'): Promise<{ error: string | null }> {
  try {
    const { error } = await supabase
      .from('school_ptm_sessions')
      .update({ status })
      .eq('id', id);
    if (error) return { error: UNREACHABLE };
    return { error: null };
  } catch {
    return { error: UNREACHABLE };
  }
}

export async function deletePtmSession(id: string): Promise<{ error: string | null }> {
  try {
    const { error } = await supabase
      .from('school_ptm_sessions')
      .delete()
      .eq('id', id);
    if (error) return { error: UNREACHABLE };
    return { error: null };
  } catch {
    return { error: UNREACHABLE };
  }
}

export async function fetchPtmAttendance(sessionId: string): Promise<{ items: PtmAttendance[]; error: string | null }> {
  try {
    const { data, error } = await supabase
      .from('school_ptm_attendance')
      .select('id, ptm_session_id, student_id, attendance_status, remarks, marked_by, marked_by_name, updated_at')
      .eq('ptm_session_id', sessionId);
    if (error) return { items: [], error: UNREACHABLE };
    return { items: (data ?? []) as PtmAttendance[], error: null };
  } catch {
    return { items: [], error: UNREACHABLE };
  }
}

export async function upsertPtmAttendance(input: {
  ptm_session_id: string;
  student_id: string;
  attendance_status: 'attended' | 'absent';
  remarks?: string | null;
  marked_by?: string | null;
  marked_by_name?: string | null;
}): Promise<{ error: string | null }> {
  try {
    const existing = await supabase
      .from('school_ptm_attendance')
      .select('id')
      .eq('ptm_session_id', input.ptm_session_id)
      .eq('student_id', input.student_id)
      .maybeSingle();
    if (existing.error) return { error: UNREACHABLE };

    if (existing.data) {
      const { error } = await supabase
        .from('school_ptm_attendance')
        .update({
          attendance_status: input.attendance_status,
          remarks: input.remarks ?? null,
          marked_by: input.marked_by ?? null,
          marked_by_name: input.marked_by_name ?? null,
          updated_at: new Date().toISOString(),
        })
        .eq('id', (existing.data as { id: string }).id);
      if (error) return { error: error.message || UNREACHABLE };
    } else {
      const { error } = await supabase
        .from('school_ptm_attendance')
        .insert({
          ptm_session_id: input.ptm_session_id,
          student_id: input.student_id,
          attendance_status: input.attendance_status,
          remarks: input.remarks ?? null,
          marked_by: input.marked_by ?? null,
          marked_by_name: input.marked_by_name ?? null,
        });
      if (error) return { error: error.message || UNREACHABLE };
    }
    return { error: null };
  } catch {
    return { error: UNREACHABLE };
  }
}
