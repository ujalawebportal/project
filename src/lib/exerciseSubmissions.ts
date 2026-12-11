import { supabase } from '@/lib/supabase';

export type ExerciseTask = {
  id: string;
  class_name: string;
  section_name: string | null;
  subject: string;
  unit_chapter: string;
  assigned_to: string;
  assigned_to_name: string;
  deadline: string;
  status: 'open' | 'locked';
  warning_issued: boolean;
  warning_note: string;
  fine_amount: number | null;
  fined: boolean;
  created_by: string;
  created_by_name: string;
  created_at: string;
  updated_at: string;
};

export type ExerciseSubmission = {
  id: string;
  task_id: string;
  submitted_by: string;
  submitted_by_name: string;
  content_text: string;
  pages: string[];
  review_status: 'pending' | 'returned' | 'approved';
  review_remarks: string;
  stars: number | null;
  reviewed_by: string | null;
  reviewed_by_name: string;
  reviewed_at: string | null;
  created_at: string;
  updated_at: string;
};

export type ExerciseDraftTask = {
  className: string;
  sectionName: string;
  subject: string;
  unitChapter: string;
  teacherId: string;
  deadline: string;
};

export type ExerciseReviewAction = 'approve' | 'return' | 'correct';

const TASK_COLUMNS = 'id, class_name, section_name, subject, unit_chapter, assigned_to, assigned_to_name, deadline, status, warning_issued, warning_note, fine_amount, fined, created_by, created_by_name, created_at, updated_at';
const SUBMISSION_COLUMNS = 'id, task_id, submitted_by, submitted_by_name, content_text, pages, review_status, review_remarks, stars, reviewed_by, reviewed_by_name, reviewed_at, created_at, updated_at';

export const todayKey = () => new Date().toISOString().slice(0, 10);

export const isPastDeadline = (task: Pick<ExerciseTask, 'deadline'>) => todayKey() > task.deadline;

export async function fetchExerciseTasks(): Promise<{ tasks: ExerciseTask[]; error: string | null }> {
  try {
    const { data, error } = await supabase
      .from('school_exercise_tasks')
      .select(TASK_COLUMNS)
      .order('deadline', { ascending: true })
      .limit(500);
    if (error) return { tasks: [], error: error.message };
    return { tasks: (data ?? []) as ExerciseTask[], error: null };
  } catch {
    return { tasks: [], error: 'Could not reach the school server.' };
  }
}

export async function fetchExerciseSubmissions(taskIds: string[]): Promise<{ submissions: ExerciseSubmission[]; error: string | null }> {
  if (taskIds.length === 0) return { submissions: [], error: null };
  try {
    const { data, error } = await supabase
      .from('school_exercise_submissions')
      .select(SUBMISSION_COLUMNS)
      .in('task_id', taskIds)
      .order('updated_at', { ascending: false })
      .limit(1000);
    if (error) return { submissions: [], error: error.message };
    const rows = ((data ?? []) as ExerciseSubmission[]).map((row) => ({
      ...row,
      pages: Array.isArray(row.pages) ? row.pages : [],
    }));
    return { submissions: rows, error: null };
  } catch {
    return { submissions: [], error: 'Could not reach the school server.' };
  }
}

export async function assignExerciseTask(draft: ExerciseDraftTask): Promise<{ error: string | null }> {
  try {
    const { error } = await supabase.rpc('exercise_task_create', {
      p_class_name: draft.className,
      p_section_name: draft.sectionName,
      p_subject: draft.subject,
      p_unit_chapter: draft.unitChapter,
      p_teacher_id: draft.teacherId,
      p_deadline: draft.deadline,
    });
    return { error: error?.message ?? null };
  } catch {
    return { error: 'Could not reach the school server.' };
  }
}

export async function extendExerciseDeadline(taskId: string, newDeadline: string): Promise<{ error: string | null }> {
  try {
    const { error } = await supabase.rpc('exercise_task_extend', {
      p_task_id: taskId,
      p_new_deadline: newDeadline,
    });
    return { error: error?.message ?? null };
  } catch {
    return { error: 'Could not reach the school server.' };
  }
}

export async function warnExerciseTask(taskId: string, note: string): Promise<{ error: string | null }> {
  try {
    const { error } = await supabase.rpc('exercise_task_warning', {
      p_task_id: taskId,
      p_note: note,
    });
    return { error: error?.message ?? null };
  } catch {
    return { error: 'Could not reach the school server.' };
  }
}

export async function fineExerciseTask(taskId: string, amount: number): Promise<{ error: string | null }> {
  try {
    const { error } = await supabase.rpc('exercise_task_fine', {
      p_task_id: taskId,
      p_amount: amount,
    });
    return { error: error?.message ?? null };
  } catch {
    return { error: 'Could not reach the school server.' };
  }
}

export async function submitExercise(taskId: string, contentText: string, pages: string[]): Promise<{ error: string | null }> {
  try {
    const { error } = await supabase.rpc('exercise_submit', {
      p_task_id: taskId,
      p_content_text: contentText,
      p_pages: pages,
    });
    return { error: error?.message ?? null };
  } catch {
    return { error: 'Could not reach the school server.' };
  }
}

export async function reviewExercise(params: {
  taskId: string;
  action: ExerciseReviewAction;
  stars?: number | null;
  remarks?: string;
  contentText?: string;
  pages?: string[];
}): Promise<{ error: string | null }> {
  try {
    const { error } = await supabase.rpc('exercise_review', {
      p_task_id: params.taskId,
      p_action: params.action,
      p_stars: params.action === 'approve' ? (params.stars ?? null) : null,
      p_remarks: params.remarks ?? '',
      p_content_text: params.contentText ?? null,
      p_pages: params.action === 'correct' ? (params.pages ?? []) : null,
    });
    return { error: error?.message ?? null };
  } catch {
    return { error: 'Could not reach the school server.' };
  }
}
