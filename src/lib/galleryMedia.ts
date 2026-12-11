import { supabase } from '@/lib/supabase';
import { logAuditEvent } from '@/lib/auditLog';
import type { UserRole } from '@/lib/auth';

export type GalleryMediaType = 'image' | 'video';
export type GalleryTargetType = 'student' | 'class';
export type GalleryStatus = 'pending' | 'approved' | 'rejected';

export type GalleryMedia = {
  id: string;
  target_type: GalleryTargetType;
  student_id: string | null;
  student_name: string | null;
  class_name: string;
  section_name: string;
  title: string;
  caption: string | null;
  media_type: GalleryMediaType;
  media_url: string;
  uploader_id: string | null;
  uploader_name: string;
  uploader_role: string;
  status: GalleryStatus;
  approved_by: string | null;
  approved_at: string | null;
  reviewed_at: string | null;
  created_at: string;
};

export type GalleryTarget = {
  studentId: string | null;
  studentName: string | null;
  className: string;
  sectionName: string;
};

export type GalleryDraft = {
  title: string;
  caption: string;
  mediaType: GalleryMediaType;
  mediaUrl: string;
  fileName: string;
};

export const GALLERY_COLUMNS =
  'id, target_type, student_id, student_name, class_name, section_name, title, caption, media_type, media_url, uploader_id, uploader_name, uploader_role, status, approved_by, approved_at, reviewed_at, created_at';

// Media is stored as a data URL, so it has to be shrunk in the browser before it is
// saved. A photograph is scaled down and re-encoded as JPEG; a video cannot be
// re-encoded without a server, so it is accepted whole and only a size limit keeps a
// single clip from filling the record.
const IMAGE_EDGE = 1600;
const IMAGE_QUALITY = 0.82;
export const MAX_VIDEO_BYTES = 25 * 1024 * 1024;

export const statusLabel = (status: GalleryStatus) => ({
  pending: 'Pending Admin Approval',
  approved: 'Approved',
  rejected: 'Rejected',
}[status]);

export const mediaTypeLabel = (type: GalleryMediaType) => (type === 'video' ? 'Video' : 'Photo');

export const uploaderRoleLabel = (role: string) => ({
  admin: 'Admin',
  teacher: 'Teacher',
  accountant: 'Accountant',
  office_assistant: 'Office Assistant',
}[role] ?? role);

// A file chosen from the device may be a photo or a video. The kind is decided from the
// file itself rather than from the field the person happened to use, so a video picked
// through the photo button is still saved as a video.
export function mediaTypeFromFile(file: File): GalleryMediaType {
  if (file.type.startsWith('video/')) return 'video';
  if (file.type.startsWith('image/')) return 'image';
  return /\.(mp4|webm|mov|m4v|ogv|avi|3gp)$/i.test(file.name) ? 'video' : 'image';
}

function readFileAsDataUrl(file: Blob): Promise<string> {
  return new Promise((resolve, reject) => {
    const reader = new FileReader();
    reader.onload = () => resolve(String(reader.result ?? ''));
    reader.onerror = () => reject(new Error('The file could not be read.'));
    reader.readAsDataURL(file);
  });
}

// A photo is centre-cropped to at most IMAGE_EDGE on its longest side and re-encoded as
// JPEG, which keeps a full-resolution phone picture from filling the database.
async function encodeImage(file: File): Promise<string> {
  const bitmap = await createImageBitmap(file);
  try {
    const scale = Math.min(1, IMAGE_EDGE / Math.max(bitmap.width, bitmap.height));
    const width = Math.max(1, Math.round(bitmap.width * scale));
    const height = Math.max(1, Math.round(bitmap.height * scale));
    const canvas = document.createElement('canvas');
    canvas.width = width;
    canvas.height = height;
    const context = canvas.getContext('2d');
    if (!context) throw new Error('Canvas unavailable');
    context.drawImage(bitmap, 0, 0, width, height);
    return canvas.toDataURL('image/jpeg', IMAGE_QUALITY);
  } finally {
    bitmap.close();
  }
}

// Turns a chosen file into the value that is stored on the record. Returns an error
// string the caller can show when the file cannot be used.
export async function prepareMedia(file: File): Promise<{ mediaType: GalleryMediaType; mediaUrl: string; error: string | null }> {
  const mediaType = mediaTypeFromFile(file);
  try {
    if (mediaType === 'image') {
      if (file.size > 20 * 1024 * 1024) {
        return { mediaType, mediaUrl: '', error: 'That photo is very large. Please choose one under 20 MB.' };
      }
      return { mediaType, mediaUrl: await encodeImage(file), error: null };
    }

    if (file.size > MAX_VIDEO_BYTES) {
      return { mediaType, mediaUrl: '', error: 'That video is over 25 MB. Please trim it or choose a shorter clip.' };
    }
    return { mediaType, mediaUrl: await readFileAsDataUrl(file), error: null };
  } catch {
    return { mediaType, mediaUrl: '', error: 'That file could not be prepared. Please try another photo or video.' };
  }
}

// ---------------------------------------------------------------------------
// Reads
// ---------------------------------------------------------------------------

export async function fetchGalleryMedia(status?: GalleryStatus): Promise<{ items: GalleryMedia[]; error: string | null }> {
  try {
    let query = supabase
      .from('school_gallery_media')
      .select(GALLERY_COLUMNS)
      .order('created_at', { ascending: false })
      .limit(200);
    if (status) query = query.eq('status', status);
    const { data, error } = await query;
    if (error) return { items: [], error: error.message };
    return { items: (data ?? []) as GalleryMedia[], error: null };
  } catch {
    return { items: [], error: 'The shared media could not be loaded.' };
  }
}

// The items a family may see: approved only, for their own child or their child's class.
export async function fetchFamilyGallery(studentIds: string[]): Promise<{ items: GalleryMedia[]; error: string | null }> {
  if (studentIds.length === 0) return { items: [], error: null };
  try {
    const { data: students, error: studentError } = await supabase
      .from('school_students')
      .select('id, class_name, section_name')
      .in('id', studentIds);
    if (studentError) return { items: [], error: studentError.message };

    const classes = Array.from(new Set((students ?? []).map((s) => (s as { class_name: string }).class_name)));
    const pairs = (students ?? []).map((s) => {
      const row = s as { class_name: string; section_name: string };
      return `${row.class_name}|${row.section_name}`;
    });

    // The database only ever returns approved items for this family, so one query for the
    // student items and one for the class items is enough.
    const [studentResult, classResult] = await Promise.all([
      supabase
        .from('school_gallery_media')
        .select(GALLERY_COLUMNS)
        .eq('status', 'approved')
        .eq('target_type', 'student')
        .in('student_id', studentIds)
        .order('created_at', { ascending: false }),
      classes.length > 0
        ? supabase
            .from('school_gallery_media')
            .select(GALLERY_COLUMNS)
            .eq('status', 'approved')
            .eq('target_type', 'class')
            .in('class_name', classes)
            .order('created_at', { ascending: false })
        : Promise.resolve({ data: [] as GalleryMedia[], error: null }),
    ]);

    if (studentResult.error) return { items: [], error: studentResult.error.message };
    if (classResult.error) return { items: [], error: classResult.error.message };

    const pairSet = new Set(pairs);
    const classItems = ((classResult.data ?? []) as GalleryMedia[]).filter((item) => pairSet.has(`${item.class_name}|${item.section_name}`));

    const seen = new Set<string>();
    const merged = [...((studentResult.data ?? []) as GalleryMedia[]), ...classItems]
      .filter((item) => (seen.has(item.id) ? false : (seen.add(item.id), true)))
      .sort((a, b) => b.created_at.localeCompare(a.created_at));

    return { items: merged, error: null };
  } catch {
    return { items: [], error: 'Your gallery could not be loaded.' };
  }
}

export async function fetchPendingGalleryCount(): Promise<number> {
  try {
    const { count, error } = await supabase
      .from('school_gallery_media')
      .select('id', { count: 'exact', head: true })
      .eq('status', 'pending');
    if (error) return 0;
    return count ?? 0;
  } catch {
    return 0;
  }
}

// ---------------------------------------------------------------------------
// Writes
// ---------------------------------------------------------------------------

export async function shareGalleryMedia(
  target: GalleryTarget,
  draft: GalleryDraft,
  uploader: { id: string; fullName: string; role: UserRole },
): Promise<{ error: string | null }> {
  try {
    const { error } = await supabase.from('school_gallery_media').insert({
      target_type: target.studentId ? 'student' : 'class',
      student_id: target.studentId,
      student_name: target.studentName,
      class_name: target.className.trim(),
      section_name: target.sectionName.trim(),
      title: draft.title.trim(),
      caption: draft.caption.trim() ? draft.caption.trim() : null,
      media_type: draft.mediaType,
      media_url: draft.mediaUrl,
      uploader_id: uploader.id,
      uploader_name: uploader.fullName,
      uploader_role: uploader.role,
      status: 'pending',
    });
    if (error) return { error: error.message };
    return { error: null };
  } catch {
    return { error: 'The photo or video could not be shared.' };
  }
}

export async function reviewGalleryMedia(
  mediaId: string,
  decision: 'approved' | 'rejected',
  label?: string,
): Promise<{ parentNotices: number; error: string | null }> {
  try {
    const { data, error } = await supabase.rpc('review_gallery_media', {
      p_media_id: mediaId,
      p_decision: decision,
    });
    if (error) return { parentNotices: 0, error: error.message };
    const payload = (data ?? {}) as { parent_notices?: number };
    const parentNotices = Number(payload.parent_notices) || 0;
    await logAuditEvent({
      action: decision === 'approved' ? 'media_approved' : 'media_rejected',
      category: 'approvals',
      entityType: 'gallery_media',
      entityId: mediaId,
      entityLabel: label ?? null,
      details: { decision, parent_notices: parentNotices },
    });
    return { parentNotices, error: null };
  } catch {
    return { parentNotices: 0, error: 'The decision could not be saved.' };
  }
}

export async function deleteGalleryMedia(mediaId: string): Promise<{ error: string | null }> {
  try {
    const { error } = await supabase.from('school_gallery_media').delete().eq('id', mediaId);
    if (error) return { error: error.message };
    return { error: null };
  } catch {
    return { error: 'The item could not be removed.' };
  }
}

// A download for the family: the stored value is already a data URL, so the browser can
// save it directly without a second request.
export function downloadMedia(item: GalleryMedia): void {
  const extension = item.media_type === 'video'
    ? (item.media_url.slice(5, item.media_url.indexOf(';')) || 'video/mp4').split('/')[1] || 'mp4'
    : 'jpg';
  const safeTitle = item.title.replace(/[^A-Za-z0-9]+/g, '-').replace(/^-+|-+$/g, '').slice(0, 60) || 'school-media';
  const link = document.createElement('a');
  link.href = item.media_url;
  link.download = `${safeTitle}.${extension}`;
  document.body.appendChild(link);
  link.click();
  link.remove();
}
