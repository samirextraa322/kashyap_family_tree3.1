import { ConflictException } from '@nestjs/common';

/**
 * "Keep" was chosen, and the thing was removed or cancelled meanwhile. A request says it means keep with `?keep=1`;
 * without it a dismissal only closes the report, which stays possible for a thing that is gone.
 */
export const contentAlreadyRemoved = () => new ConflictException({
  errorCode: 'CONTENT_ALREADY_REMOVED',
  message: 'This was removed or cancelled meanwhile, so it was not kept.',
  messageNepali: 'यो बीचमा हटाइएको वा रद्द भएको छ, त्यसैले यसलाई राख्ने निर्णय भएन।',
});
