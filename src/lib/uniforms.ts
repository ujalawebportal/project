import { supabase } from '@/lib/supabase';

export type UniformSeason = 'summer' | 'winter';
export type UniformGender = 'boys' | 'girls';

export type UniformEntry = {
  id: string;
  season: UniformSeason;
  gender: UniformGender;
  description: string;
  image_url: string | null;
  created_at: string;
  updated_at: string;
};

const UNREACHABLE = 'Could not reach the school server. Check your connection and try again.';

export const SEASON_LABELS: Record<UniformSeason, string> = {
  summer: 'Summer Uniform',
  winter: 'Winter Uniform',
};

export const GENDER_LABELS: Record<UniformGender, string> = {
  boys: 'Boys',
  girls: 'Girls',
};

export async function fetchUniforms(): Promise<{ uniforms: UniformEntry[]; error: string | null }> {
  try {
    const { data, error } = await supabase
      .from('school_uniforms')
      .select('id, season, gender, description, image_url, created_at, updated_at')
      .order('season')
      .order('gender');
    if (error) return { uniforms: [], error: UNREACHABLE };
    return { uniforms: (data ?? []) as UniformEntry[], error: null };
  } catch {
    return { uniforms: [], error: UNREACHABLE };
  }
}

export async function saveUniform(input: {
  id?: string | null;
  season: UniformSeason;
  gender: UniformGender;
  description: string;
  image_url?: string | null;
}): Promise<{ error: string | null }> {
  try {
    if (input.id) {
      const { error } = await supabase
        .from('school_uniforms')
        .update({
          season: input.season,
          gender: input.gender,
          description: input.description,
          image_url: input.image_url ?? null,
          updated_at: new Date().toISOString(),
        })
        .eq('id', input.id);
      if (error) return { error: error.message || UNREACHABLE };
    } else {
      const { data: session } = await supabase.auth.getUser();
      const { error } = await supabase
        .from('school_uniforms')
        .insert({
          season: input.season,
          gender: input.gender,
          description: input.description,
          image_url: input.image_url ?? null,
          created_by: session.user?.id ?? null,
        });
      if (error) return { error: error.message || UNREACHABLE };
    }
    return { error: null };
  } catch {
    return { error: UNREACHABLE };
  }
}

export async function deleteUniform(id: string): Promise<{ error: string | null }> {
  try {
    const { error } = await supabase
      .from('school_uniforms')
      .delete()
      .eq('id', id);
    if (error) return { error: UNREACHABLE };
    return { error: null };
  } catch {
    return { error: UNREACHABLE };
  }
}

const safeUniformImageName = (name: string) => name.replace(/[^a-zA-Z0-9._-]+/g, '-').slice(-80) || 'uniform';

export async function uploadUniformImage(file: File): Promise<{ url: string; error: string | null }> {
  if (!file.type.startsWith('image/')) {
    return { url: '', error: 'Please choose an image file (PNG, JPEG or WebP).' };
  }
  try {
    const { data: session } = await supabase.auth.getUser();
    const userId = session.user?.id;
    if (!userId) return { url: '', error: 'Your session has ended. Sign in again to upload.' };

    const path = `${userId}/uniform-${Date.now()}-${safeUniformImageName(file.name)}`;
    const { error } = await supabase.storage
      .from('whatsapp-attachments')
      .upload(path, file, { contentType: file.type, upsert: false });
    if (error) return { url: '', error: 'The image could not be uploaded. Please try again.' };

    const { data: signed, error: signError } = await supabase.storage
      .from('whatsapp-attachments')
      .createSignedUrl(path, 60 * 60 * 24 * 365);
    if (signError || !signed?.signedUrl) {
      return { url: '', error: 'The image uploaded but its link could not be created.' };
    }
    return { url: signed.signedUrl, error: null };
  } catch {
    return { url: '', error: 'The image could not be uploaded. Check your connection and try again.' };
  }
}
