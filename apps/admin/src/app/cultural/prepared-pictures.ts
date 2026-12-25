import { ApiClient } from '../../lib/api-client';

/** `credit` already names the licence. */
interface Credit { description: string; descriptionNepali: string; credit: string; licenseUrl: string; source: string }
export interface NeedsPicture { slug: string; title: string }

async function base64(file: Blob): Promise<string> {
  const bytes = new Uint8Array(await file.arrayBuffer());
  let text = '';
  for (let i = 0; i < bytes.length; i += 0x8000) {
    text += String.fromCharCode.apply(null, Array.from(bytes.subarray(i, i + 0x8000)));
  }
  return btoa(text);
}

/**
 * Sends the pictures that come with the portal through the normal upload, one by one. One that fails is named
 * and the others go on; pressing the button again tries only the articles that still have none.
 */
export async function addPreparedPictures(
  articles: NeedsPicture[], token: string, progress: (done: number) => void,
): Promise<{ added: number; failed: string[] }> {
  const failed: string[] = [];
  let added = 0;
  let credits: Record<string, Credit | undefined> = {};
  try {
    const response = await fetch('/prepared-articles/credits.json', { cache: 'no-store' });
    if (response.ok) credits = await response.json();
  } catch {
    // Every article is named below as one without its picture.
  }
  for (let i = 0; i < articles.length; i++) {
    const { slug, title } = articles[i];
    progress(i + 1);
    try {
      const credit = credits[slug];
      const response = credit && (await fetch(`/prepared-articles/${slug}.jpg`));
      if (!credit || !response || !response.ok) throw new Error('no picture came with this version of the portal');
      const { assetId } = await ApiClient.cultural<{ assetId: string }>('/pictures', token, 'POST', {
        clientUploadId: crypto.randomUUID(), mimeType: 'image/jpeg', dataBase64: await base64(await response.blob()),
      });
      await ApiClient.cultural('/documents/prepared/picture', token, 'POST', {
        slug, pictureAssetId: assetId, pictureDescription: `${credit.descriptionNepali} / ${credit.description}`,
        pictureCredit: credit.credit, pictureSource: credit.licenseUrl ? `${credit.source} (${credit.licenseUrl})` : credit.source,
      });
      added++;
    } catch (e) {
      failed.push(`${title} (${(e as Error).message})`);
    }
  }
  return { added, failed };
}
