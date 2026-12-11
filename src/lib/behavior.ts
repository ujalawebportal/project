import { supabase } from '@/lib/supabase';

export type BehaviorType = 'positive' | 'minor_warning' | 'serious_complaint';
export type BehaviorCategory = 'discipline' | 'uniform' | 'homework' | 'behavior';

export type BehaviorEntry = {
  id: string;
  student_id: string;
  student_name: string;
  class_name: string;
  section_name: string;
  entry_date: string;
  entry_type: BehaviorType;
  category: BehaviorCategory;
  description: string;
  show_on_portal: boolean;
  recorded_by: string | null;
  recorded_by_name: string | null;
  created_at: string;
  updated_at: string;
};

export type BehaviorDraft = {
  student_id: string;
  student_name: string;
  class_name: string;
  section_name: string;
  entry_date: string;
  entry_type: BehaviorType;
  category: BehaviorCategory;
  description: string;
  show_on_portal: boolean;
};

export const BEHAVIOR_TYPES: { value: BehaviorType; label: string }[] = [
  { value: 'positive', label: 'Positive / Appreciation' },
  { value: 'minor_warning', label: 'Minor Warning' },
  { value: 'serious_complaint', label: 'Serious Complaint' },
];

export const BEHAVIOR_CATEGORIES: { value: BehaviorCategory; label: string }[] = [
  { value: 'discipline', label: 'Discipline' },
  { value: 'uniform', label: 'Uniform / Cleanliness' },
  { value: 'homework', label: 'Homework' },
  { value: 'behavior', label: 'Behavior' },
];

const UNREACHABLE = 'Could not reach the school server. Check your connection and try again.';

const COLUMNS = 'id, student_id, student_name, class_name, section_name, entry_date, entry_type, category, description, show_on_portal, recorded_by, recorded_by_name, created_at, updated_at';

export async function fetchBehaviorEntries(): Promise<{ entries: BehaviorEntry[]; error: string | null }> {
  try {
    const { data, error } = await supabase
      .from('school_student_behavior')
      .select(COLUMNS)
      .order('entry_date', { ascending: false })
      .order('created_at', { ascending: false });
    if (error) return { entries: [], error: UNREACHABLE };
    return { entries: (data ?? []) as BehaviorEntry[], error: null };
  } catch {
    return { entries: [], error: UNREACHABLE };
  }
}

export async function addBehaviorEntry(draft: BehaviorDraft, recordedBy: string | null, recordedByName: string | null): Promise<{ error: string | null }> {
  try {
    const { error } = await supabase
      .from('school_student_behavior')
      .insert({
        student_id: draft.student_id,
        student_name: draft.student_name,
        class_name: draft.class_name,
        section_name: draft.section_name,
        entry_date: draft.entry_date,
        entry_type: draft.entry_type,
        category: draft.category,
        description: draft.description,
        show_on_portal: draft.show_on_portal,
        recorded_by: recordedBy,
        recorded_by_name: recordedByName,
      });
    if (error) return { error: error.message || UNREACHABLE };
    return { error: null };
  } catch {
    return { error: UNREACHABLE };
  }
}

export async function updateBehaviorEntry(id: string, patch: Partial<BehaviorDraft>): Promise<{ error: string | null }> {
  try {
    const { error } = await supabase
      .from('school_student_behavior')
      .update({
        ...patch,
        updated_at: new Date().toISOString(),
      })
      .eq('id', id);
    if (error) return { error: error.message || UNREACHABLE };
    return { error: null };
  } catch {
    return { error: UNREACHABLE };
  }
}

export async function deleteBehaviorEntry(id: string): Promise<{ error: string | null }> {
  try {
    const { error } = await supabase
      .from('school_student_behavior')
      .delete()
      .eq('id', id);
    if (error) return { error: UNREACHABLE };
    return { error: null };
  } catch {
    return { error: UNREACHABLE };
  }
}

export type PortalBehaviorEntry = {
  id: string;
  student_name: string;
  class_name: string;
  section_name: string;
  entry_date: string;
  entry_type: BehaviorType;
  category: BehaviorCategory;
  description: string;
  recorded_by_name: string | null;
};

export async function fetchPortalBehavior(studentId: string): Promise<{ entries: PortalBehaviorEntry[]; error: string | null }> {
  try {
    const { data, error } = await supabase.rpc('portal_my_behavior', { p_student_id: studentId });
    if (error) return { entries: [], error: UNREACHABLE };
    return { entries: (data ?? []) as PortalBehaviorEntry[], error: null };
  } catch {
    return { entries: [], error: UNREACHABLE };
  }
}
