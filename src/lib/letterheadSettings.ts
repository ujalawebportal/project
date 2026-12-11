// The active letterhead — what prints at the top of every A4 document.
//
// Two modes exist:
//   default  the built-in letterhead drawn from the school profile (logo, name in
//            English and Urdu, contact lines, PSRA emblem)
//   uploaded a PNG/JPG picture of the school's own pre-printed letterhead paper,
//            drawn full-width at the top of every document instead of the built-in one
//
// When the default mode is active, one of four built-in colour samples can be chosen
// and its editable fields (name, tagline/address line, contact line, accent colour)
// are applied to every printed header.
//
// Settings live in localStorage under one key and are shared through a small store
// shaped like the school logo store: primed synchronously, updated everywhere on save.

import { useEffect, useState } from 'react';

export type LetterheadMode = 'default' | 'uploaded';

export type LetterheadTemplateId = 'classic-navy' | 'modern-emerald' | 'royal-maroon' | 'minimalist';

export type LetterheadFields = {
  schoolName: string;
  tagline: string;
  contact: string;
  accent: string;
};

export type LetterheadSettings = {
  mode: LetterheadMode;
  templateId: LetterheadTemplateId;
  fields: LetterheadFields;
  uploadedImage: string;
  // False until the school saves a choice of its own, so a school that has never
  // touched this card keeps printing the built-in letterhead unchanged.
  customized: boolean;
};

export const LETTERHEAD_TEMPLATES: { id: LetterheadTemplateId; name: string; fields: LetterheadFields }[] = [
  {
    id: 'classic-navy',
    name: 'Classic Navy',
    fields: {
      schoolName: 'Ujala Public School',
      tagline: 'Est. 2003 · Recognised by the Board of Education',
      contact: 'Phone: 0300-0000000  ·  info@ujalaschool.edu.pk',
      accent: '#1d4e79',
    },
  },
  {
    id: 'modern-emerald',
    name: 'Modern Emerald',
    fields: {
      schoolName: 'Ujala Public School',
      tagline: 'Learn today, lead tomorrow',
      contact: 'Phone: 0300-0000000  ·  admissions@ujalaschool.edu.pk',
      accent: '#1f7a4d',
    },
  },
  {
    id: 'royal-maroon',
    name: 'Royal Maroon',
    fields: {
      schoolName: 'Ujala Public School',
      tagline: 'Knowledge · Character · Service',
      contact: 'Phone: 0300-0000000  ·  office@ujalaschool.edu.pk',
      accent: '#7c2d2d',
    },
  },
  {
    id: 'minimalist',
    name: 'Minimalist',
    fields: {
      schoolName: 'Ujala Public School',
      tagline: '',
      contact: 'Phone: 0300-0000000',
      accent: '#37414b',
    },
  },
];

export const DEFAULT_LETTERHEAD_TEMPLATE: LetterheadTemplateId = 'classic-navy';

const STORAGE_KEY = 'schooldesk_letterhead';

const DEFAULT_SETTINGS: LetterheadSettings = {
  mode: 'default',
  templateId: DEFAULT_LETTERHEAD_TEMPLATE,
  fields: LETTERHEAD_TEMPLATES[0].fields,
  uploadedImage: '',
  customized: false,
};

const MAX_UPLOADED_DATA_URL = 1_400_000;

export function readLetterheadSettings(): LetterheadSettings {
  try {
    const raw = localStorage.getItem(STORAGE_KEY);
    if (!raw) return DEFAULT_SETTINGS;
    const parsed = JSON.parse(raw) as Partial<LetterheadSettings>;
    const mode = parsed.mode === 'uploaded' ? 'uploaded' : 'default';
    const templateId = LETTERHEAD_TEMPLATES.some((template) => template.id === parsed.templateId)
      ? (parsed.templateId as LetterheadTemplateId)
      : DEFAULT_LETTERHEAD_TEMPLATE;
    const template = LETTERHEAD_TEMPLATES.find((item) => item.id === templateId) ?? LETTERHEAD_TEMPLATES[0];
    const fields = typeof parsed.fields === 'object' && parsed.fields !== null
      ? {
          schoolName: String(parsed.fields.schoolName ?? template.fields.schoolName),
          tagline: String(parsed.fields.tagline ?? template.fields.tagline),
          contact: String(parsed.fields.contact ?? template.fields.contact),
          accent: String(parsed.fields.accent ?? template.fields.accent),
        }
      : template.fields;
    return {
      mode,
      templateId,
      fields,
      uploadedImage: typeof parsed.uploadedImage === 'string' ? parsed.uploadedImage : '',
      customized: parsed.customized === true,
    };
  } catch {
    return DEFAULT_SETTINGS;
  }
}

export function saveLetterheadSettings(settings: LetterheadSettings): { error: string | null } {
  try {
    localStorage.setItem(STORAGE_KEY, JSON.stringify(settings));
    cached = settings;
    notifyListeners();
    return { error: null };
  } catch {
    return { error: 'The letterhead could not be saved on this device. A smaller image may fit.' };
  }
}

export function letterheadImageTooLarge(dataUrl: string): boolean {
  return dataUrl.length > MAX_UPLOADED_DATA_URL;
}

// ============================================================================
// Shared store
// ============================================================================

let cached: LetterheadSettings | null = null;
const listeners = new Set<(settings: LetterheadSettings) => void>();

function notifyListeners() {
  if (cached) listeners.forEach((listener) => listener(cached as LetterheadSettings));
}

function currentSettings(): LetterheadSettings {
  if (!cached) cached = readLetterheadSettings();
  return cached;
}

export function useLetterheadSettings(): LetterheadSettings {
  const [settings, setSettings] = useState<LetterheadSettings>(() => currentSettings());
  useEffect(() => {
    setSettings(currentSettings());
    listeners.add(setSettings);
    return () => {
      listeners.delete(setSettings);
    };
  }, []);
  return settings;
}
