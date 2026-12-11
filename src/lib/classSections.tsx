import { createContext, useCallback, useContext, useEffect, useMemo, useState, type ReactNode } from 'react';
import { supabase } from '@/lib/supabase';
import { useAuth } from '@/lib/auth';

// The names the app ships with. They are used until the school's own list has loaded,
// and as the fallback when the list cannot be reached, so a dropdown is never empty.
export const DEFAULT_CLASS_NAMES = [
  'Class 1', 'Class 2', 'Class 3', 'Class 4', 'Class 5',
  'Class 6', 'Class 7', 'Class 8', 'Class 9', 'Class 10',
];

// Every class starts with the same four sections; the school then renames or replaces
// them per class, so Nursery can have Rose and Jasmine while Class 1 keeps A and B.
export const DEFAULT_SECTION_NAMES = ['A', 'B', 'C', 'D'];

const CLASS_CACHE_KEY = 'schooldesk_class_names';
const SECTION_CACHE_KEY = 'schooldesk_sections_by_class';

export type NameUsage = { name: string; students: number; others: number };

export type RenameResult = { error: string | null; students: number; others: number };

export type SectionsByClass = Record<string, string[]>;

type ClassSectionValue = {
  classes: string[];
  // Every section name in the school, in one flat list. Screens that are not tied to a
  // single class (bulk reports, "All sections" filters) use this.
  allSections: string[];
  // The sections that belong to one class, in the school's own order.
  sectionsByClass: SectionsByClass;
  sectionsFor: (className: string | null | undefined) => string[];
  loading: boolean;
  refresh: () => Promise<void>;
  renameClass: (from: string, to: string) => Promise<RenameResult>;
  addClass: (name: string) => Promise<string | null>;
  removeClass: (name: string) => Promise<string | null>;
  saveClassOrder: (names: string[]) => Promise<string | null>;
  addSectionToClass: (className: string, name: string) => Promise<string | null>;
  renameSectionInClass: (className: string, from: string, to: string) => Promise<RenameResult>;
  removeSectionFromClass: (className: string, name: string) => Promise<string | null>;
  saveSectionOrder: (className: string, names: string[]) => Promise<string | null>;
};

const ClassSectionContext = createContext<ClassSectionValue | undefined>(undefined);

const readCache = <T,>(key: string, fallback: T, isValid: (value: unknown) => boolean): T => {
  try {
    const raw = window.localStorage.getItem(key);
    if (!raw) return fallback;
    const parsed: unknown = JSON.parse(raw);
    return isValid(parsed) ? (parsed as T) : fallback;
  } catch {
    return fallback;
  }
};

const writeCache = (key: string, value: unknown) => {
  try { window.localStorage.setItem(key, JSON.stringify(value)); } catch { /* a full or blocked store is not worth interrupting the app for */ }
};

const isNameList = (value: unknown): boolean =>
  Array.isArray(value) && value.every((item) => typeof item === 'string');

const isSectionsByClass = (value: unknown): boolean =>
  typeof value === 'object' && value !== null && !Array.isArray(value)
  && Object.values(value as Record<string, unknown>).every(isNameList);

const clean = (names: string[]) => {
  const seen = new Set<string>();
  const out: string[] = [];
  names.forEach((name) => {
    const trimmed = name.trim();
    const key = trimmed.toLowerCase();
    if (!trimmed || seen.has(key)) return;
    seen.add(key);
    out.push(trimmed);
  });
  return out;
};

const defaultSectionsByClass = (classes: string[]): SectionsByClass => {
  const map: SectionsByClass = {};
  classes.forEach((name) => { map[name] = [...DEFAULT_SECTION_NAMES]; });
  return map;
};

// A plain, readable reason from the database's own checks; anything else is reported
// generically so a raw server message never reaches the office.
const messageFrom = (error: { message?: string; code?: string } | null, fallback: string): string => {
  if (error?.code === 'P0001' && error.message) return error.message;
  return fallback;
};

export function ClassSectionProvider({ children }: { children: ReactNode }) {
  const { profile, loading: authLoading } = useAuth();
  const userId = profile?.id ?? null;
  const [classes, setClasses] = useState<string[]>(() => readCache(CLASS_CACHE_KEY, DEFAULT_CLASS_NAMES, isNameList));
  const [sectionsByClass, setSectionsByClass] = useState<SectionsByClass>(
    () => readCache(SECTION_CACHE_KEY, defaultSectionsByClass(DEFAULT_CLASS_NAMES), isSectionsByClass),
  );
  const [loading, setLoading] = useState(true);

  const load = useCallback(async () => {
    const [classResult, sectionResult] = await Promise.all([
      supabase.from('school_class_names').select('class_name, sort_order').order('sort_order').order('class_name'),
      supabase.from('school_sections').select('class_name, section_name, sort_order').order('sort_order').order('section_name'),
    ]);

    let nextClasses = classes;
    if (!classResult.error && classResult.data) {
      const names = clean(classResult.data.map((row) => String((row as { class_name: string }).class_name)));
      if (names.length) { setClasses(names); writeCache(CLASS_CACHE_KEY, names); nextClasses = names; }
    }
    if (!sectionResult.error && sectionResult.data) {
      const grouped: SectionsByClass = {};
      (sectionResult.data as { class_name: string; section_name: string }[]).forEach((row) => {
        const className = String(row.class_name ?? '').trim();
        const sectionName = String(row.section_name ?? '').trim();
        if (!className || !sectionName) return;
        if (!grouped[className]) grouped[className] = [];
        grouped[className].push(sectionName);
      });
      const cleaned: SectionsByClass = {};
      Object.entries(grouped).forEach(([className, names]) => { cleaned[className] = clean(names); });
      // A class with no rows yet still needs something to offer in its dropdown.
      nextClasses.forEach((className) => { if (!cleaned[className]) cleaned[className] = []; });
      setSectionsByClass(cleaned);
      writeCache(SECTION_CACHE_KEY, cleaned);
    }
    setLoading(false);
  }, [classes]);

  useEffect(() => {
    if (authLoading) return;
    if (!userId) { setLoading(false); return; }
    void load();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [authLoading, userId]);

  const sectionsFor = useCallback((className: string | null | undefined): string[] => {
    const key = (className ?? '').trim();
    if (!key) return [];
    return sectionsByClass[key] ?? [];
  }, [sectionsByClass]);

  const allSections = useMemo(() => {
    const seen = new Set<string>();
    const out: string[] = [];
    Object.values(sectionsByClass).forEach((names) => {
      names.forEach((name) => {
        const lower = name.toLowerCase();
        if (seen.has(lower)) return;
        seen.add(lower);
        out.push(name);
      });
    });
    return out;
  }, [sectionsByClass]);

  const renameClass = useCallback(async (from: string, to: string): Promise<RenameResult> => {
    const { data, error } = await supabase.rpc('rename_school_class', { p_from: from, p_to: to });
    if (error) return { error: messageFrom(error, 'The class could not be renamed. Please try again.'), students: 0, others: 0 };
    await load();
    const payload = (data ?? {}) as { students?: number; others?: number };
    return { error: null, students: Number(payload.students ?? 0), others: Number(payload.others ?? 0) };
  }, [load]);

  const addClass = useCallback(async (name: string): Promise<string | null> => {
    const trimmed = name.trim();
    if (!trimmed) return 'Enter a class name.';
    const nextOrder = classes.length ? classes.length + 1 : 1;
    const { error } = await supabase.from('school_class_names').insert({ class_name: trimmed, sort_order: nextOrder });
    if (error) return error.code === '23505' ? 'A class with that name already exists.' : 'The class could not be added. Please try again.';
    // A brand-new class starts with the four names the app ships with, so its Section
    // dropdown is never empty and the office can rename them to its own words.
    const { error: seedError } = await supabase.from('school_sections').insert(
      DEFAULT_SECTION_NAMES.map((sectionName, index) => ({ class_name: trimmed, section_name: sectionName, sort_order: index + 1 })),
    );
    if (seedError) return 'The class was added, but its starting sections could not be set up. Please add them from the Sections tab.';
    await load();
    return null;
  }, [classes.length, load]);

  const removeClass = useCallback(async (name: string): Promise<string | null> => {
    const { error } = await supabase.from('school_class_names').delete().eq('class_name', name.trim());
    if (error) return 'The class could not be removed. Please try again.';
    await load();
    return null;
  }, [load]);

  const saveClassOrder = useCallback(async (names: string[]): Promise<string | null> => {
    const { error } = await supabase.rpc('set_school_class_order', { p_names: names });
    if (error) return messageFrom(error, 'The class order could not be saved.');
    await load();
    return null;
  }, [load]);

  const addSectionToClass = useCallback(async (className: string, name: string): Promise<string | null> => {
    const { error } = await supabase.rpc('add_class_section', { p_class: className, p_name: name });
    if (error) return messageFrom(error, 'The section could not be added. Please try again.');
    await load();
    return null;
  }, [load]);

  const renameSectionInClass = useCallback(async (className: string, from: string, to: string): Promise<RenameResult> => {
    const { data, error } = await supabase.rpc('rename_class_section', { p_class: className, p_from: from, p_to: to });
    if (error) return { error: messageFrom(error, 'The section could not be renamed. Please try again.'), students: 0, others: 0 };
    await load();
    const payload = (data ?? {}) as { students?: number; others?: number };
    return { error: null, students: Number(payload.students ?? 0), others: Number(payload.others ?? 0) };
  }, [load]);

  const removeSectionFromClass = useCallback(async (className: string, name: string): Promise<string | null> => {
    const { error } = await supabase.rpc('remove_class_section', { p_class: className, p_name: name });
    if (error) return messageFrom(error, 'The section could not be removed. Please try again.');
    await load();
    return null;
  }, [load]);

  const saveSectionOrder = useCallback(async (className: string, names: string[]): Promise<string | null> => {
    const { error } = await supabase.rpc('set_class_section_order', { p_class: className, p_names: names });
    if (error) return messageFrom(error, 'The section order could not be saved.');
    await load();
    return null;
  }, [load]);

  const value = useMemo<ClassSectionValue>(() => ({
    classes, allSections, sectionsByClass, sectionsFor, loading, refresh: load,
    renameClass, addClass, removeClass, saveClassOrder,
    addSectionToClass, renameSectionInClass, removeSectionFromClass, saveSectionOrder,
  }), [
    classes, allSections, sectionsByClass, sectionsFor, loading, load,
    renameClass, addClass, removeClass, saveClassOrder,
    addSectionToClass, renameSectionInClass, removeSectionFromClass, saveSectionOrder,
  ]);

  return <ClassSectionContext.Provider value={value}>{children}</ClassSectionContext.Provider>;
}

export function useClassSections() {
  const ctx = useContext(ClassSectionContext);
  if (!ctx) throw new Error('useClassSections must be used within ClassSectionProvider');
  return ctx;
}

export const useClassOptions = () => useClassSections().classes;

// The sections belonging to one class, in the school's own order. Pass the class the
// user has currently chosen; the list is empty until a class is chosen.
export const useSectionsForClass = (className: string | null | undefined) => useClassSections().sectionsFor(className);

// An existing record may carry a name that is no longer in the list, because the school
// renamed it after the record was written. The current value is added back so a dropdown
// never shows blank and saving does not silently erase it.
export const withCurrent = (names: string[], value: string | null | undefined) => {
  const trimmed = (value ?? '').trim();
  if (!trimmed || names.some((name) => name.toLowerCase() === trimmed.toLowerCase())) return names;
  return [...names, trimmed];
};

// How many records already use each class name. The manage screen uses these counts to
// warn before a name is removed, and to refuse a removal that would strand a record.
export async function fetchClassUsage(): Promise<Map<string, NameUsage>> {
  const { data, error } = await supabase.rpc('school_class_usage');
  if (error || !data) return new Map();
  const map = new Map<string, NameUsage>();
  (data as { class_name: string; students: number; others: number }[]).forEach((row) => {
    map.set(String(row.class_name), { name: String(row.class_name), students: Number(row.students ?? 0), others: Number(row.others ?? 0) });
  });
  return map;
}

// How many records use each section of one class. Counts are per class, because two
// classes may both have a section called "A" with very different numbers of students.
export async function fetchSectionUsage(className: string): Promise<Map<string, NameUsage>> {
  const { data, error } = await supabase.rpc('class_section_usage', { p_class: className });
  if (error || !data) return new Map();
  const map = new Map<string, NameUsage>();
  (data as { section_name: string; students: number; others: number }[]).forEach((row) => {
    map.set(String(row.section_name), { name: String(row.section_name), students: Number(row.students ?? 0), others: Number(row.others ?? 0) });
  });
  return map;
}

// The staff who can be named as a class teacher: everyone whose role is Teacher and who
// is still active.
export async function fetchTeacherNames(): Promise<string[]> {
  const { data, error } = await supabase
    .from('user_profiles')
    .select('full_name, role, status')
    .eq('role', 'teacher')
    .eq('status', 'active')
    .order('full_name');
  if (error || !data) return [];
  return clean((data as { full_name: string | null }[]).map((row) => String(row.full_name ?? '')));
}
