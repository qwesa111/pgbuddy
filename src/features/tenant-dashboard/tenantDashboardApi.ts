import {supabase} from '../../lib/supabase';
export interface Stay {property_removed_at?:string|null;property_code?:string;administrative_checkout_reason?:string|null;id:string;onboarding_id?:string;property_id:string;property_name:string;property_category?:string;status:string;room_number?:string;floor_name?:string;floor_id?:string;bed_id?:string;bed_code?:string;complete_address?:string;city?:string;locality?:string;joining_date:string;planned_checkout?:string;stay_type:'MONTHLY'|'DAILY';base_rent:number;agreed_rent:number;discount:number;updated_at:string}
export interface Meal {day_of_week:number;meal_type:string;is_available:boolean;dishes:string[];description?:string;dietary_type?:string;start_time?:string;end_time?:string;is_special?:boolean}
export interface FoodResult {stay:Stay|null;food:null|{food_available:boolean;menu_configuration_mode:string};menu:Meal[];server_time:string}
export interface Bill {id:string;invoice_number:string;invoice_type:string;billing_model:string;period_start:string;period_end:string;chargeable_days:number;agreed_rent:number;discount:number;invoice_amount:number;original_invoice_amount?:number;adjustment_debit?:number;adjustment_credit?:number;adjustment_net?:number;effective_invoice_amount?:number;allocated:number;balance:number;original_due_date:string;final_payment_deadline:string;lifecycle_status:string;payment_state:string;deadline_state:string|null}
export interface Allocation {invoice_number:string;amount:number;period_start:string;period_end:string;void:boolean}
export interface Payment {id:string;amount:number;method:string;received_date:string;receipt_number:string;reversed_at:string|null;corrected:boolean;allocations:Allocation[];property_name?:string;tenant_name?:string;reference?:string;media_id?:string}
export interface RentSummary {billed:number;original_billed?:number;adjustment_debit?:number;adjustment_credit?:number;allocated:number;outstanding:number;received:number;unallocated_credit:number;invoice_count:number;billing_initialized:boolean;billing_model:string|null}
export interface Complaint {id:string;reference:string;stay_id:string;property_id:string;property_name:string;room_number:string|null;tenant_name?:string;category:string;title:string;description:string;priority:string;status:string;version:number;created_at:string;updated_at:string;resolved_at:string|null;latest_response?:string;history?:{id:string;status:string;response:string|null;created_at:string;actor_name:string}[]}
export interface Page<T>{items:T[];total:number}
export async function tenantRpc<T>(name:string,args:Record<string,unknown>={}):Promise<T>{const{data,error}=await supabase.rpc(name,args);if(error)throw new Error(error.code==='PGRST202'?'This module needs its reviewed database update before it can load live records.':error.message);return data as T;}
export const tenantDashboardApi={
 current:()=>tenantRpc<Stay|null>('tenant_current_stay_v1'),
 stays:(page=0)=>tenantRpc<{items:Stay[];totalCount:number}>('tenant_stay_history_v1',{p_offset:page*20,p_limit:20}),
 food:()=>tenantRpc<FoodResult>('tenant_food_menu_v1'),
 summary:(stay:string)=>tenantRpc<RentSummary>('tenant_rent_summary_v1',{p_stay_id:stay}),
 bills:(stay:string,filter='',from='',to='',page=0)=>tenantRpc<Page<Bill>>('tenant_rent_bills_v1',{p_stay_id:stay,p_filter:filter,p_from:from||null,p_to:to||null,p_page:page}),
 payments:(stay:string,method='',from='',to='',page=0)=>tenantRpc<Page<Payment>>('tenant_rent_payments_v1',{p_stay_id:stay,p_method:method,p_from:from||null,p_to:to||null,p_page:page}),
 payment:(id:string)=>tenantRpc<Payment>('tenant_rent_payment_detail_v1',{p_payment_id:id}),
 complaints:(owner=false,property:string|null=null,status='',page=0)=>tenantRpc<Page<Complaint>&{counts:Record<string,number>}>('complaints_list_v1',{p_owner:owner,p_property_id:property,p_status:status,p_page:page}),
 complaint:(id:string,owner=false)=>tenantRpc<Complaint>('complaint_detail_v1',{p_id:id,p_owner:owner}),
 createComplaint:(category:string,title:string,description:string,priority:string,key:string)=>tenantRpc<{id:string;reference:string}>('tenant_complaint_create_v1',{p_category:category,p_title:title,p_description:description,p_priority:priority,p_request_key:key}),
 updateComplaint:(c:Complaint,status:string,response:string,key:string)=>tenantRpc<void>('owner_complaint_update_v1',{p_id:c.id,p_version:c.version,p_status:status,p_response:response,p_request_key:key}),
 proof:async(paymentId:string,mediaId:string)=>{const {data,error}=await supabase.functions.invoke('payment-media-read-url',{body:{paymentId,mediaId}});if(error)throw new Error(error.message);if(data?.error)throw new Error(data.error.message);if(typeof data?.url!=='string'||!data.url.startsWith('https://'))throw new Error('Payment proof unavailable');return data.url as string;},
};
