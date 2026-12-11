import { useEffect, useState } from 'react';
import { supabase } from '@/lib/supabase';
import { useAuth } from '@/lib/auth';

export type TeacherSection = { class_name: string; section_name: string };

export type TeacherScope = {
  // The class and section pairs the teacher is responsible for, the classes those belong
  // to, and the subjects they hold. Empty means nothing has been assigned yet.
  sections: TeacherSection[];
  classes: string[];
  subjects: string[];
};

const EMPTY: TeacherScope = { sections: [], classes: [], subjects: [] };

const normalized = (value: string | null | undefined) => (value ?? '').trim().toLowerCase();

// A teacher's reach is written in two places, and the class teacher post carries no user id:
// `school_sections.class_teacher` holds the name typed against the section, while
// `school_staff_subject_assignments` holds the periods by staff user id. Both are read here so
// every screen asks one question — which class and section may this teacher work in — instead
// of each re-inventing the lookup.
export async function fetchTeacherScope(userId: string | null, fullName: string | null): Promise<TeacherScope> {
  const name = normalized(fullName);
  const [sectionsResult, subjectsResult] = await Promise.all([
    supabase.from('school_sections').select('class_name, section_name, class_teacher'),
    userId
      ? supabase.from('school_staff_subject_assignments').select('class_name, section_name, subject_name').eq('staff_user_id', userId)
      : Promise.resolve({ data: [] as { class_name: string; section_name: string | null; subject_name: string | null }[] }),
  ]);

  const sections = new Map<string, TeacherSection>();
  const classes = new Set<string>();
  const subjects = new Set<string>();

  const add = (className: string | null, sectionName: string | null) => {
    if (!className) return;
    classes.add(className);
    if (!sectionName) return;
    sections.set(`${className}|||${sectionName}`, { class_name: className, section_name: sectionName });
  };

  for (const row of (sectionsResult.data ?? []) as { class_name: string; section_name: string | null; class_teacher: string | null }[]) {
    if (name && normalized(row.class_teacher) === name) add(row.class_name, row.section_name);
  }
  for (const row of (subjectsResult.data ?? []) as { class_name: string; section_name: string | null; subject_name: string | null }[]) {
    add(row.class_name, row.section_name);
    if (row.subject_name) subjects.add(row.subject_name);
  }

  return {
    sections: Array.from(sections.values()).sort((a, b) => a.class_name.localeCompare(b.class_name) || a.section_name.localeCompare(b.section_name)),
    classes: Array.from(classes).sort((a, b) => a.localeCompare(b)),
    subjects: Array.from(subjects).sort((a, b) => a.localeCompare(b)),
  };
}

// A screen that must stay inside the teacher's own classes calls this. Any other role is
// handed an empty scope, so the caller can treat "not a teacher" and "no assignment" the
// same way and simply show everything.
export function useTeacherScope(): { scope: TeacherScope; isTeacher: boolean; loading: boolean } {
  const { profile } = useAuth();
  const isTeacher = profile?.role === 'teacher';
  const [scope, setScope] = useState<TeacherScope>(EMPTY);
  const [loading, setLoading] = useState(isTeacher);

  useEffect(() => {
    if (!isTeacher) { setScope(EMPTY); setLoading(false); return; }
    let cancelled = false;
    setLoading(true);
    void fetchTeacherScope(profile?.id ?? null, profile?.full_name ?? null).then((result) => {
      if (cancelled) return;
      setScope(result);
      setLoading(false);
    });
    return () => { cancelled = true; };
  }, [isTeacher, profile?.id, profile?.full_name]);

  return { scope, isTeacher, loading };
}

// A class and section pair inside the teacher's reach. A teacher with nothing assigned is
// given nothing rather than the whole school.
export function inTeacherScope(scope: TeacherScope, className: string | null | undefined, sectionName: string | null | undefined): boolean {
  if (!className) return false;
  return scope.sections.some((entry) => entry.class_name === className && entry.section_name === (sectionName ?? ''));
}

// The sections of one class that fall inside the teacher's reach, in roster order.
export function sectionsInScope(scope: TeacherScope, className: string): string[] {
  return scope.sections.filter((entry) => entry.class_name === className).map((entry) => entry.section_name);
}

// The school's own class list, narrowed to the teacher's classes and kept in the school's
// order. A teacher with nothing assigned is offered nothing rather than the whole school.
export function scopedClasses(scope: TeacherScope, all: string[]): string[] {
  const allowed = new Set(scope.classes);
  return all.filter((name) => allowed.has(name));
}

// One class's section list, narrowed the same way.
export function scopedSections(scope: TeacherScope, className: string, all: string[]): string[] {
  const allowed = new Set(sectionsInScope(scope, className));
  return all.filter((name) => allowed.has(name));
}
