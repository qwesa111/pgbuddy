export interface PublicationPhotoManifestItem {
  photoId: string;
  objectKey: string;
  isChanged: boolean;
}

export function changedPublicationPhotos(
  manifest: PublicationPhotoManifestItem[],
): PublicationPhotoManifestItem[] {
  return manifest.filter((photo) => photo.isChanged);
}

export function changedPublicationObjectKeys(
  manifest: PublicationPhotoManifestItem[],
): string[] {
  return changedPublicationPhotos(manifest).map((photo) => photo.objectKey);
}

export function publicationCanRetry(status: 'PENDING' | 'PUBLISHING' | 'PUBLISHED' | 'FAILED'): boolean {
  return status === 'FAILED' || status === 'PENDING';
}
