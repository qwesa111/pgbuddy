import { paymentMediaHandler } from '../_shared/payment-media.ts';
Deno.serve(paymentMediaHandler('confirm'));
