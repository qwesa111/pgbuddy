const MAX_SOURCE_BYTES = 10 * 1024 * 1024;
const MAX_EDGE_PIXELS = 1600;
const TARGET_MAX_BYTES = 300 * 1024;
const SUPPORTED_IMAGE_TYPES = new Set(['image/jpeg', 'image/png', 'image/webp']);

function encodeCanvas(canvas: HTMLCanvasElement, type: string, quality: number): Promise<Blob | null> {
  return new Promise((resolve) => canvas.toBlob(resolve, type, quality));
}

export async function preparePropertyImage(file: File): Promise<File> {
  if (!SUPPORTED_IMAGE_TYPES.has(file.type)) {
    throw new Error('Choose a JPEG, PNG, or WebP photograph.');
  }
  if (file.size < 1 || file.size > MAX_SOURCE_BYTES) {
    throw new Error('Each original photograph must be no larger than 10 MB.');
  }
  if (typeof createImageBitmap !== 'function') {
    throw new Error('This browser cannot safely optimize photographs. Try a current browser.');
  }

  let bitmap: ImageBitmap;
  try {
    bitmap = await createImageBitmap(file);
  } catch {
    throw new Error('This file could not be decoded as a photograph.');
  }
  try {
    const scale = Math.min(1, MAX_EDGE_PIXELS / Math.max(bitmap.width, bitmap.height));
    const width = Math.max(1, Math.round(bitmap.width * scale));
    const height = Math.max(1, Math.round(bitmap.height * scale));
    if (file.size <= TARGET_MAX_BYTES && width === bitmap.width && height === bitmap.height) return file;
    const canvas = document.createElement('canvas');
    const context = canvas.getContext('2d');
    if (!context) throw new Error('Photograph optimization is unavailable in this browser.');
    let bestBlob: Blob | null = null;
    let outputType = 'image/webp';
    for (const edge of [MAX_EDGE_PIXELS, 1280, 1024]) {
      const edgeScale = Math.min(1, edge / Math.max(bitmap.width, bitmap.height));
      canvas.width = Math.max(1, Math.round(bitmap.width * edgeScale));
      canvas.height = Math.max(1, Math.round(bitmap.height * edgeScale));
      context.drawImage(bitmap, 0, 0, canvas.width, canvas.height);
      for (const quality of [0.82, 0.72, 0.62, 0.52]) {
        let blob = await encodeCanvas(canvas, 'image/webp', quality);
        if (!blob) throw new Error('Photograph optimization failed.');
        if (blob.type !== 'image/webp') {
          blob = await encodeCanvas(canvas, 'image/jpeg', quality);
          if (!blob || blob.type !== 'image/jpeg') {
            throw new Error('This browser does not support a safe photograph encoding format.');
          }
          outputType = 'image/jpeg';
        }
        bestBlob = blob;
        if (blob.size <= TARGET_MAX_BYTES) break;
      }
      if (bestBlob?.size && bestBlob.size <= TARGET_MAX_BYTES) break;
    }
    if (!bestBlob || bestBlob.size > MAX_SOURCE_BYTES) {
      throw new Error('The optimized photograph is larger than 10 MB. Choose a smaller image.');
    }
    const safeName = file.name.replace(/\.[^.]+$/, '').replace(/[^a-zA-Z0-9_-]/g, '-').slice(0, 80) || 'property-photo';
    const extension = outputType === 'image/webp' ? 'webp' : 'jpg';
    return new File([bestBlob], `${safeName}.${extension}`, { type: outputType, lastModified: Date.now() });
  } finally {
    bitmap.close();
  }
}
