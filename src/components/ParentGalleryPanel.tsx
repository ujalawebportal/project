import { useEffect, useMemo, useState } from 'react';
import { Download, Images, Video } from 'lucide-react';
import { MediaLightbox } from '@/components/MediaLightbox';
import {
  downloadMedia,
  fetchFamilyGallery,
  mediaTypeLabel,
  type GalleryMedia,
} from '@/lib/galleryMedia';

// The family's gallery: only the photos and videos an administrator has approved, for the
// child themselves or the child's whole class. Anything still waiting for approval is not
// visible here at all.
export function ParentGalleryPanel({
  studentIds,
  studentNames,
  title = 'Photos & Videos',
}: {
  studentIds: string[];
  studentNames: Record<string, string>;
  title?: string;
}) {
  const [items, setItems] = useState<GalleryMedia[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [filter, setFilter] = useState<string>('all');
  const [viewing, setViewing] = useState<GalleryMedia | null>(null);

  useEffect(() => {
    if (studentIds.length === 0) { setLoading(false); return; }
    let cancelled = false;
    void (async () => {
      const result = await fetchFamilyGallery(studentIds);
      if (cancelled) return;
      setItems(result.items);
      setError(result.error);
      setLoading(false);
    })();
    return () => { cancelled = true; };
  }, [studentIds]);

  // The children who actually have something to show, so the filter row only offers
  // meaningful choices.
  const childrenWithMedia = useMemo(() => {
    const ids = new Set<string>();
    for (const item of items) if (item.student_id) ids.add(item.student_id);
    return studentIds.filter((id) => ids.has(id));
  }, [items, studentIds]);

  const visible = useMemo(
    () => (filter === 'all' ? items : items.filter((item) => item.student_id === filter)),
    [items, filter],
  );

  const audience = (item: GalleryMedia) => {
    if (item.target_type === 'class') return `Whole class · ${item.class_name} ${item.section_name}`;
    return studentNames[item.student_id ?? ''] ?? item.student_name ?? 'your child';
  };

  return (
    <section className="panel parent-notices-panel parent-gallery-panel">
      <div className="panel-header">
        <div>
          <span className="eyebrow">Approved by the school</span>
          <h2>{title}</h2>
          <p className="panel-subtitle">Photos and videos the school has shared and an administrator has approved. Open one for a full-screen view or to download it.</p>
        </div>
        <Images size={20} />
      </div>

      {error && <p className="dmc-warning">{error}</p>}

      {loading ? (
        <p className="empty-state">Loading your gallery…</p>
      ) : items.length === 0 ? (
        <p className="empty-state">No photos or videos yet. When a teacher shares a picture or clip and the school approves it, it will appear here.</p>
      ) : (
        <>
          {childrenWithMedia.length > 1 && (
            <div className="gallery-filter-row">
              <button type="button" className={`gallery-filter-chip ${filter === 'all' ? 'active' : ''}`} onClick={() => setFilter('all')}>
                All children
              </button>
              {childrenWithMedia.map((id) => (
                <button key={id} type="button" className={`gallery-filter-chip ${filter === id ? 'active' : ''}`} onClick={() => setFilter(id)}>
                  {studentNames[id] ?? 'Child'}
                </button>
              ))}
            </div>
          )}

          <div className="gallery-grid gallery-grid-parent">
            {visible.map((item) => (
              <article className="gallery-card" key={item.id}>
                <button type="button" className="gallery-card-media" onClick={() => setViewing(item)}>
                  {item.media_type === 'video'
                    ? <><video src={item.media_url} muted playsInline /><span className="gallery-play"><Video size={20} /></span></>
                    : <img src={item.media_url} alt={item.title} />}
                </button>
                <div className="gallery-card-body">
                  <strong>{item.title}</strong>
                  <small>{mediaTypeLabel(item.media_type)} · {audience(item)} · {new Date(item.created_at).toLocaleDateString(undefined, { day: '2-digit', month: 'short', year: 'numeric' })}</small>
                  {item.caption && <p className="gallery-card-caption">{item.caption}</p>}
                </div>
                <div className="gallery-card-actions">
                  <button type="button" className="live-mini" onClick={() => setViewing(item)}>View full screen</button>
                  <button type="button" className="live-mini" onClick={() => downloadMedia(item)}><Download size={13} /> Download</button>
                </div>
              </article>
            ))}
          </div>
        </>
      )}

      {viewing && <MediaLightbox item={viewing} onClose={() => setViewing(null)} />}
    </section>
  );
}
