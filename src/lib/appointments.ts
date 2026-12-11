import { supabase } from '@/lib/supabase';

export type MeetWith = 'principal' | 'class_teacher';
export type AppointmentStatus = 'pending' | 'approved' | 'declined';

export type Appointment = {
  id: string;
  student_id: string | null;
  requester_name: string;
  requester_user_id: string | null;
  meet_with: MeetWith;
  preferred_date: string;
  preferred_time: string;
  reason: string;
  status: AppointmentStatus;
  admin_note: string | null;
  confirmed_date: string | null;
  confirmed_time: string | null;
  venue: string | null;
  target_user_id: string | null;
  decided_at: string | null;
  decided_by: string | null;
  created_at: string;
};

export type Availability = {
  id: string;
  owner_user_id: string;
  owner_role: MeetWith;
  available_days: string[];
  start_time: string;
  end_time: string;
  note: string | null;
  updated_at: string;
};

const UNREACHABLE = 'Could not reach the school server. Check your connection and try again.';

const APPT_COLUMNS = 'id, student_id, requester_name, requester_user_id, meet_with, preferred_date, preferred_time, reason, status, admin_note, confirmed_date, confirmed_time, venue, target_user_id, decided_at, decided_by, created_at';

export async function fetchMyAppointments(userId: string): Promise<{ appointments: Appointment[]; error: string | null }> {
  try {
    const { data, error } = await supabase
      .from('school_appointments')
      .select(APPT_COLUMNS)
      .eq('requester_user_id', userId)
      .order('created_at', { ascending: false });
    if (error) return { appointments: [], error: UNREACHABLE };
    return { appointments: (data ?? []) as Appointment[], error: null };
  } catch {
    return { appointments: [], error: UNREACHABLE };
  }
}

export async function fetchAllAppointments(): Promise<{ appointments: Appointment[]; error: string | null }> {
  try {
    const { data, error } = await supabase
      .from('school_appointments')
      .select(APPT_COLUMNS)
      .order('created_at', { ascending: false });
    if (error) return { appointments: [], error: UNREACHABLE };
    return { appointments: (data ?? []) as Appointment[], error: null };
  } catch {
    return { appointments: [], error: UNREACHABLE };
  }
}

export async function fetchTeacherAppointments(userId: string): Promise<{ appointments: Appointment[]; error: string | null }> {
  try {
    const { data, error } = await supabase
      .from('school_appointments')
      .select(APPT_COLUMNS)
      .eq('target_user_id', userId)
      .order('created_at', { ascending: false });
    if (error) return { appointments: [], error: UNREACHABLE };
    return { appointments: (data ?? []) as Appointment[], error: null };
  } catch {
    return { appointments: [], error: UNREACHABLE };
  }
}

export async function createAppointment(input: {
  student_id?: string | null;
  requester_name: string;
  meet_with: MeetWith;
  preferred_date: string;
  preferred_time: string;
  reason: string;
  target_user_id?: string | null;
}): Promise<{ error: string | null }> {
  try {
    const { data: session } = await supabase.auth.getUser();
    const userId = session.user?.id ?? null;
    if (!userId) return { error: 'Your session has ended. Sign in again to book an appointment.' };
    const { error } = await supabase
      .from('school_appointments')
      .insert({
        student_id: input.student_id ?? null,
        requester_name: input.requester_name,
        requester_user_id: userId,
        meet_with: input.meet_with,
        preferred_date: input.preferred_date,
        preferred_time: input.preferred_time,
        reason: input.reason,
        target_user_id: input.target_user_id ?? null,
      });
    if (error) return { error: error.message || UNREACHABLE };
    return { error: null };
  } catch {
    return { error: UNREACHABLE };
  }
}

export async function confirmAppointment(
  id: string,
  status: AppointmentStatus,
  confirmedDate: string,
  confirmedTime: string,
  venue?: string,
  adminNote?: string,
): Promise<{ error: string | null }> {
  try {
    const { error } = await supabase
      .from('school_appointments')
      .update({
        status,
        confirmed_date: confirmedDate || null,
        confirmed_time: confirmedTime || null,
        venue: venue || null,
        admin_note: adminNote || null,
        decided_at: new Date().toISOString(),
        decided_by: (await supabase.auth.getUser()).data.user?.id ?? null,
      })
      .eq('id', id);
    if (error) return { error: UNREACHABLE };
    return { error: null };
  } catch {
    return { error: UNREACHABLE };
  }
}

export async function updateAppointmentStatus(
  id: string,
  status: AppointmentStatus,
  adminNote?: string,
): Promise<{ error: string | null }> {
  try {
    const { error } = await supabase
      .from('school_appointments')
      .update({
        status,
        admin_note: adminNote ?? null,
        decided_at: new Date().toISOString(),
        decided_by: (await supabase.auth.getUser()).data.user?.id ?? null,
      })
      .eq('id', id);
    if (error) return { error: UNREACHABLE };
    return { error: null };
  } catch {
    return { error: UNREACHABLE };
  }
}

export async function deleteAppointment(id: string): Promise<{ error: string | null }> {
  try {
    const { error } = await supabase
      .from('school_appointments')
      .delete()
      .eq('id', id);
    if (error) return { error: UNREACHABLE };
    return { error: null };
  } catch {
    return { error: UNREACHABLE };
  }
}

// ===== Availability =====

export async function fetchAvailability(ownerRole?: MeetWith): Promise<{ availability: Availability[]; error: string | null }> {
  try {
    let query = supabase
      .from('school_appointment_availability')
      .select('id, owner_user_id, owner_role, available_days, start_time, end_time, note, updated_at');
    if (ownerRole) query = query.eq('owner_role', ownerRole);
    const { data, error } = await query;
    if (error) return { availability: [], error: UNREACHABLE };
    return { availability: (data ?? []) as Availability[], error: null };
  } catch {
    return { availability: [], error: UNREACHABLE };
  }
}

export async function fetchMyAvailability(userId: string): Promise<{ availability: Availability | null; error: string | null }> {
  try {
    const { data, error } = await supabase
      .from('school_appointment_availability')
      .select('id, owner_user_id, owner_role, available_days, start_time, end_time, note, updated_at')
      .eq('owner_user_id', userId)
      .maybeSingle();
    if (error) return { availability: null, error: UNREACHABLE };
    return { availability: (data as Availability) ?? null, error: null };
  } catch {
    return { availability: null, error: UNREACHABLE };
  }
}

export async function upsertAvailability(input: {
  owner_role: MeetWith;
  available_days: string[];
  start_time: string;
  end_time: string;
  note?: string;
}): Promise<{ error: string | null }> {
  try {
    const { data: session } = await supabase.auth.getUser();
    const userId = session.user?.id ?? null;
    if (!userId) return { error: 'Your session has ended. Sign in again.' };

    const { data: existing } = await supabase
      .from('school_appointment_availability')
      .select('id')
      .eq('owner_user_id', userId)
      .maybeSingle();

    if (existing?.id) {
      const { error } = await supabase
        .from('school_appointment_availability')
        .update({
          owner_role: input.owner_role,
          available_days: input.available_days,
          start_time: input.start_time,
          end_time: input.end_time,
          note: input.note || null,
          updated_at: new Date().toISOString(),
        })
        .eq('id', existing.id);
      if (error) return { error: UNREACHABLE };
    } else {
      const { error } = await supabase
        .from('school_appointment_availability')
        .insert({
          owner_user_id: userId,
          owner_role: input.owner_role,
          available_days: input.available_days,
          start_time: input.start_time,
          end_time: input.end_time,
          note: input.note || null,
        });
      if (error) return { error: UNREACHABLE };
    }
    return { error: null };
  } catch {
    return { error: UNREACHABLE };
  }
}

export const MEET_WITH_LABELS: Record<MeetWith, string> = {
  principal: 'Principal',
  class_teacher: 'Class Teacher',
};

export const APPOINTMENT_STATUS_LABELS: Record<AppointmentStatus, string> = {
  pending: 'Pending',
  approved: 'Approved',
  declined: 'Declined',
};

export const DAYS_OF_WEEK = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
