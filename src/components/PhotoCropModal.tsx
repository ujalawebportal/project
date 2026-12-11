import { useCallback, useMemo, useRef, useState } from 'react';
import { Check, CircleAlert as AlertCircle, Crop, ImageDown, X } from 'lucide-react';

// The on-screen cropping square. The saved file is always this size, so every
// student photo lands in round avatars and printed sheets the same way.
const STAGE = 320;
const OUTPUT = 320;
const OUTPUT_QUALITY = 0.85;
const MAX_ZOOM = 3;

// A preview-and-crop stop between choosing (or taking) a photo and saving it:
// the picture can be dragged into place and zoomed inside a square frame, and
// only the framed part is handed back to the form.
export function PhotoCropModal({ imageSrc, onCropped, onClose, onToast }: {
  imageSrc: string;
  onCropped: (dataUrl: string) => void;
  onClose: () => void;
  onToast: (message: string) => void;
}) {
  const imageRef = useRef<HTMLImageElement>(null);
  const stageRef = useRef<HTMLDivElement>(null);
  const [natural, setNatural] = useState<{ width: number; height: number } | null>(null);
  const [failed, setFailed] = useState(false);
  const [zoom, setZoom] = useState(1);
  const [offset, setOffset] = useState({ x: 0, y: 0 });
  const dragRef = useRef<{ pointerId: number; startX: number; startY: number; baseX: number; baseY: number } | null>(null);
  const [dragging, setDragging] = useState(false);

  // The frame shrinks on short screens, so the maths reads the real rendered size
  // instead of assuming the full 320px square is on display.
  const stageSize = () => stageRef.current?.clientWidth || STAGE;

  const baseScale = useMemo(() => (
    natural ? Math.max(STAGE / natural.width, STAGE / natural.height) : 1
  ), [natural]);
  const scale = baseScale * zoom;
  const drawn = natural ? { width: natural.width * scale, height: natural.height * scale } : null;

  const clamp = useCallback((point: { x: number; y: number }, dims: { width: number; height: number }) => {
    const size = stageSize();
    return {
      x: Math.min(0, Math.max(size - dims.width, point.x)),
      y: Math.min(0, Math.max(size - dims.height, point.y)),
    };
  }, []);

  const handleLoaded = () => {
    const img = imageRef.current;
    if (!img || !img.naturalWidth) { setFailed(true); return; }
    const dims = { width: img.naturalWidth, height: img.naturalHeight };
    const size = stageSize();
    setNatural(dims);
    setZoom(1);
    // The picture fills the frame as large as it can and sits dead centre, so a
    // freshly chosen photo starts perfectly framed around the middle.
    const base = Math.max(size / dims.width, size / dims.height);
    const fitted = { width: dims.width * base, height: dims.height * base };
    setOffset(clamp({ x: (size - fitted.width) / 2, y: (size - fitted.height) / 2 }, fitted));
  };

  const changeZoom = (next: number) => {
    if (!natural || !drawn) return;
    const size = stageSize();
    // Keep whichever point of the picture sits in the middle of the frame in
    // place while the slider moves, so zooming does not fling the face away.
    const centre = { x: size / 2 - offset.x, y: size / 2 - offset.y };
    const ratio = next / zoom;
    const nextDims = { width: natural.width * baseScale * next, height: natural.height * baseScale * next };
    setZoom(next);
    setOffset(clamp({ x: size / 2 - centre.x * ratio, y: size / 2 - centre.y * ratio }, nextDims));
  };

  const onPointerDown = (event: React.PointerEvent<HTMLDivElement>) => {
    if (!drawn) return;
    event.currentTarget.setPointerCapture(event.pointerId);
    dragRef.current = { pointerId: event.pointerId, startX: event.clientX, startY: event.clientY, baseX: offset.x, baseY: offset.y };
    setDragging(true);
  };
  const onPointerMove = (event: React.PointerEvent<HTMLDivElement>) => {
    const drag = dragRef.current;
    if (!drag || drag.pointerId !== event.pointerId || !drawn) return;
    setOffset(clamp({ x: drag.baseX + event.clientX - drag.startX, y: drag.baseY + event.clientY - drag.startY }, drawn));
  };
  const onPointerUp = () => { dragRef.current = null; setDragging(false); };

  const applyCrop = () => {
    const img = imageRef.current;
    if (!img || !natural) return;
    try {
      const size = stageSize();
      const canvas = document.createElement('canvas');
      canvas.width = OUTPUT;
      canvas.height = OUTPUT;
      const context = canvas.getContext('2d');
      if (!context) throw new Error('Canvas unavailable');
      context.imageSmoothingQuality = 'high';
      context.drawImage(img, -offset.x / scale, -offset.y / scale, size / scale, size / scale, 0, 0, OUTPUT, OUTPUT);
      onCropped(canvas.toDataURL('image/jpeg', OUTPUT_QUALITY));
      onClose();
    } catch {
      onToast('The photo could not be cropped — please try a different picture');
    }
  };

  return (
    <div className="notice-overlay" onClick={onClose}>
      <section className="notice-modal photo-crop-modal" onClick={(event) => event.stopPropagation()}>
        <div className="notice-preview-top">
          <span className="eyebrow"><Crop size={14} /> Student photo</span>
          <button type="button" className="close-button" onClick={onClose} aria-label="Close photo preview"><X size={18} /></button>
        </div>

        <h2 className="payroll-modal-title">Preview and crop</h2>
        <p className="payroll-modal-sub">Drag the picture to position the face in the ring, zoom if needed, then use it. Only the framed part is saved.</p>

        <div
          ref={stageRef}
          className={`photo-crop-stage${dragging ? ' dragging' : ''}`}
          onPointerDown={onPointerDown}
          onPointerMove={onPointerMove}
          onPointerUp={onPointerUp}
          onPointerCancel={onPointerUp}
        >
          {failed ? (
            <div className="photo-crop-message">
              <AlertCircle size={22} />
              <span>This picture could not be opened. Go back and choose a different image file.</span>
            </div>
          ) : (
            <>
              <img
                ref={imageRef}
                src={imageSrc}
                alt="Student photo preview"
                className="photo-crop-img"
                draggable={false}
                onLoad={handleLoaded}
                onError={() => setFailed(true)}
                style={drawn ? {
                  width: drawn.width,
                  height: drawn.height,
                  transform: `translate(${offset.x}px, ${offset.y}px)`,
                } : undefined}
              />
              {natural && <span className="photo-crop-guide" aria-hidden="true" />}
              {!natural && (
                <div className="photo-crop-message">
                  <ImageDown size={22} />
                  <span>Preparing the picture…</span>
                </div>
              )}
            </>
          )}
        </div>

        {natural && !failed && (
          <label className="photo-crop-zoom">
            <span>Zoom</span>
            <input
              type="range"
              min={1}
              max={MAX_ZOOM}
              step={0.01}
              value={zoom}
              onChange={(event) => changeZoom(Number(event.target.value))}
              aria-label="Zoom the photo"
            />
          </label>
        )}

        <div className="notice-preview-actions">
          <button type="button" className="secondary-button" onClick={onClose}>Cancel</button>
          <button type="button" className="primary-button" onClick={applyCrop} disabled={!natural || failed}>
            <Check size={16} /> Use this photo
          </button>
        </div>
      </section>
    </div>
  );
}
