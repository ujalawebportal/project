import { useEffect } from 'react';
import { Download, X } from 'lucide-react';
import { downloadMedia, mediaTypeLabel, uploaderRoleLabel, type GalleryMedia } from '@/lib/galleryMedia';

// The full-screen view of one shared photo or video. It is used by both the administrator
// (to preview before approving) and the family (to look through the gallery), so it only
// shows what the record carries and offers a download.
export function MediaLightbox({ item, onClose }: { item: GalleryMedia; onClose: () => void }) {
  useEffect(() => {
    const onKey = (event: KeyboardEvent) => { if (event.key === 'Escape') onClose(); };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, [onClose]);

  const audience = item.target_type === 'class'
    ? `Whole class · ${item.class_name} ${item.section_name}`
    : item.student_name || 'One student';

  return (
    <div className="gallery-lightbox" role="dialog" aria-modal="true" onClick={onClose}>
      <div className="gallery-lightbox-inner" onClick={(event) => event.stopPropagation()}>
        <button type="button" className="gallery-lightbox-close" onClick={onClose} aria-label="Close"><X size={20} /></button>
        <div className="gallery-lightbox-stage">
          {item.media_type === 'video' ? (
            <video src={item.media_url} controls autoPlay playsInline />
          ) : (
            <img src={item.media_url} alt={item.title} />
          )}
        </div>
        <div className="gallery-lightbox-meta">
          <div>
            <span className="eyebrow">{mediaTypeLabel(item.media_type)} · {audience}</span>
            <h3>{item.title}</h3>
            {item.caption && <p>{item.caption}</p>}
            <small>Shared by {item.uploader_name} ({uploaderRoleLabel(item.uploader_role)}) · {new Date(item.created_at).toLocaleString(undefined, { dateStyle: 'medium', timeStyle: 'short' })}</small>
          </div>
          <button type="button" className="secondary-button" onClick={() => downloadMedia(item)}>
            <Download size={15} /> Download
          </button>
        </div>
      </div>
    </div>
  );
}
