import { supabase } from '@/lib/supabase';

export type PrincipalMessage = {
  id: string;
  greeting: string;
  body: string;
  staff_greeting: string;
  staff_body: string;
  principal_name: string;
  designation: string;
  photo_url: string | null;
  updated_at: string;
};

const UNREACHABLE = 'Could not reach the school server. Check your connection and try again.';

export async function fetchPrincipalMessage(): Promise<{ message: PrincipalMessage | null; error: string | null }> {
  try {
    const { data, error } = await supabase
      .from('principal_message')
      .select('id, greeting, body, staff_greeting, staff_body, principal_name, designation, photo_url, updated_at')
      .eq('id', 'default')
      .maybeSingle();
    if (error) return { message: null, error: UNREACHABLE };
    return { message: data as PrincipalMessage | null, error: null };
  } catch {
    return { message: null, error: UNREACHABLE };
  }
}

export type PrincipalMessageInput = {
  greeting: string;
  body: string;
  staff_greeting: string;
  staff_body: string;
  principal_name: string;
  designation: string;
  photo_url: string | null;
};

export async function savePrincipalMessage(input: PrincipalMessageInput): Promise<{ error: string | null }> {
  try {
    const { error } = await supabase
      .from('principal_message')
      .upsert({
        id: 'default',
        greeting: input.greeting,
        body: input.body,
        staff_greeting: input.staff_greeting,
        staff_body: input.staff_body,
        principal_name: input.principal_name,
        designation: input.designation,
        photo_url: input.photo_url,
        updated_at: new Date().toISOString(),
      });
    if (error) return { error: error.message || UNREACHABLE };
    return { error: null };
  } catch {
    return { error: UNREACHABLE };
  }
}

function compressToDataUrl(file: File, maxSize: number): Promise<string> {
  return new Promise((resolve, reject) => {
    const url = URL.createObjectURL(file);
    const img = new Image();
    img.onload = () => {
      const scale = Math.min(1, maxSize / Math.max(img.width, img.height));
      const width = Math.max(1, Math.round(img.width * scale));
      const height = Math.max(1, Math.round(img.height * scale));
      const canvas = document.createElement('canvas');
      canvas.width = width;
      canvas.height = height;
      const ctx = canvas.getContext('2d');
      URL.revokeObjectURL(url);
      if (!ctx) { reject(new Error('Canvas unavailable')); return; }
      ctx.drawImage(img, 0, 0, width, height);
      resolve(canvas.toDataURL('image/jpeg', 0.85));
    };
    img.onerror = () => { URL.revokeObjectURL(url); reject(new Error('Image failed to load')); };
    img.src = url;
  });
}

export async function preparePrincipalPhoto(file: File): Promise<{ dataUrl: string } | { error: string }> {
  if (!file.type.startsWith('image/')) return { error: 'Choose an image file (PNG, JPEG or WebP).' };
  try {
    const dataUrl = await compressToDataUrl(file, 400);
    if (dataUrl.length > 800000) return { error: 'That image is too large. Try a smaller one.' };
    return { dataUrl };
  } catch {
    return { error: 'Could not read that image. Please try another.' };
  }
}
