import assert from 'node:assert/strict';
import {createServer} from 'vite';
import react from '@vitejs/plugin-react';
import tailwind from '@tailwindcss/vite';
import {chromium} from '../node_modules/.m43-test-tools/node_modules/playwright-core/index.mjs';
const stay={id:'stay-1',property_id:'pg-1',property_name:'Test PG',status:'ACTIVE',room_number:'201',bed_code:'B',floor_name:'Second floor',joining_date:'2026-11-01',stay_type:'MONTHLY',agreed_rent:8500};
const bill={id:'bill-1',invoice_number:'INV-001',invoice_type:'MONTHLY_FULL',billing_model:'MONTHLY_FIXED_DATE',period_start:'2026-11-01',period_end:'2026-11-30',chargeable_days:30,agreed_rent:8500,discount:0,invoice_amount:8500,allocated:3000,balance:5500,original_due_date:'2026-11-05',final_payment_deadline:'2026-11-10',lifecycle_status:'ISSUED',payment_state:'PARTIAL',deadline_state:'OVERDUE'};
const payment={id:'payment-1',amount:3000,method:'UPI',received_date:'2026-11-05',receipt_number:'REC-001',reversed_at:null,corrected:true,allocations:[{invoice_number:'INV-001',amount:3000,period_start:bill.period_start,period_end:bill.period_end,void:false}],property_name:stay.property_name,tenant_name:'Test Tenant',media_id:'media-1'};
let complaint={id:'complaint-1',reference:'CMP-000001',stay_id:stay.id,property_id:stay.property_id,property_name:stay.property_name,room_number:'201',category:'Water Supply',title:'Water pressure issue',description:'Low water pressure in the bathroom.',priority:'NORMAL',status:'OPEN',version:1,created_at:'2026-12-17T08:00:00Z',updated_at:'2026-12-17T08:00:00Z',resolved_at:null,history:[]};
const event={id:'event-1',version:1,title:'Founder meetup',source:'PG_BUDDY',category:'Startup Networking',organizer:'Test Community',mode:'OFFLINE',city:'Hyderabad',state:'Telangana',starts_at:'2027-02-01T10:00:00Z',ends_at:'2027-02-01T12:00:00Z',opens_at:'2026-12-01T00:00:00Z',closes_at:'2027-02-01T09:00:00Z',timezone:'Asia/Kolkata',price_inr:0,capacity:50,waitlist:true,registration_enabled:true,audience:'ALL',show_events:true,show_explore:true,featured:true,publication:'PUBLISHED',publish_at:null,event_status:'UPCOMING',availability:'OPEN',content:{overview:'Meet fellow founders.'},saved:false};
let noStay=false,foodMode='configured';
const calls=[];
const server=await createServer({configFile:false,plugins:[react(),tailwind()],server:{host:'127.0.0.1',port:4183,strictPort:true},define:{'import.meta.env.VITE_SUPABASE_URL':JSON.stringify('https://test.invalid'),'import.meta.env.VITE_SUPABASE_PUBLISHABLE_KEY':JSON.stringify('isolated-test-key')}});
let browser;
try{
 await server.listen();
 browser=await chromium.launch({executablePath:'C:/Program Files/Google/Chrome/Application/chrome.exe',headless:true});
 const context=await browser.newContext();
 await context.route('**/*',async route=>{
  const u=new URL(route.request().url());if(u.hostname==='127.0.0.1')return route.continue();
  if(u.hostname!=='test.invalid')return route.abort();
  const name=u.pathname.split('/').pop();const body=route.request().postDataJSON()||{};calls.push({name,body});let data;
  switch(name){
   case 'tenant_current_stay_v1':data=noStay?null:stay;break;
   case 'tenant_stay_history_v1':data={items:[{...stay,id:'old-stay',status:'CHECKED_OUT'}],totalCount:1};break;
   case 'tenant_food_menu_v1':data={stay:noStay?null:stay,food:foodMode==='null'?null:{food_available:foodMode!=='off',menu_configuration_mode:'SAME_DAILY'},menu:['BREAKFAST','LUNCH','SNACKS','DINNER'].map(meal_type=>({day_of_week:1,meal_type,is_available:true,dishes:['Rice','Vegetables'],start_time:'08:00',end_time:'10:00',dietary_type:'VEG'})),server_time:new Date().toISOString()};break;
   case 'tenant_rent_summary_v1':data={billed:8500,allocated:3000,outstanding:5500,received:3500,unallocated_credit:500,invoice_count:1,billing_initialized:true,billing_model:'MONTHLY_FIXED_DATE'};break;
   case 'tenant_rent_bills_v1':data={items:[bill],total:1};break;
   case 'tenant_rent_payments_v1':data={items:[payment],total:1};break;
   case 'tenant_rent_payment_detail_v1':data=payment;break;
   case 'payment-media-read-url':data={url:'https://test.invalid/proof.svg'};break;
   case 'proof.svg':return route.fulfill({contentType:'image/svg+xml',body:'<svg xmlns="http://www.w3.org/2000/svg" width="300" height="400"><rect width="300" height="400" fill="white"/><text x="20" y="40">Isolated proof fixture</text></svg>'});
   case 'complaints_list_v1':data={items:[complaint],total:1,counts:{total:1,open:1,in_progress:0,resolved:0}};break;
   case 'complaint_detail_v1':data=complaint;break;
   case 'tenant_complaint_create_v1':data={id:complaint.id,reference:complaint.reference};break;
   case 'owner_complaint_update_v1':complaint={...complaint,status:body.p_status,version:2,latest_response:body.p_response,history:[{id:'history-1',status:body.p_status,response:body.p_response,created_at:new Date().toISOString(),actor_name:'Test Owner'}]};data=null;break;
   case 'startup_events_list_v1':data={items:[event],total:1};break;
   case 'startup_event_preferences_get_v1':data={in_app:false,email:false};break;
   default:return route.fulfill({status:400,contentType:'application/json',body:JSON.stringify({message:`Unexpected fixture API ${name}`})});
  }
  return route.fulfill({contentType:'application/json',body:JSON.stringify(data)});
 });
 const page=await context.newPage();const errors=[];page.on('pageerror',e=>errors.push(e.message));
 const go=async(screen,width=390,theme='light')=>{await page.setViewportSize({width,height:844});await page.goto(`http://127.0.0.1:4183/tests/fixtures/tenant-dashboard.html?screen=${screen}&theme=${theme}`);await page.locator(screen==='events'?'.event-card':screen==='food'?'.td-grid':screen==='rent'?'.td-summary':'.td-grid').waitFor();};
 for(const width of [320,390,768,1440])for(const theme of ['light','dark'])for(const screen of ['food','rent','complaints','events']){
  await go(screen,width,theme);
  assert(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth+1),`${screen} overflows at ${width} ${theme}`);
 }
 await go('rent');await page.getByRole('button',{name:'View Bill Details'}).click();await page.getByText('Discount snapshot').waitFor();await page.getByRole('button',{name:'Close dialog',exact:true}).click();
 await page.getByRole('tab',{name:'Payment History'}).click();await page.getByRole('button',{name:'View Details / Proof'}).click();await page.getByRole('button',{name:'View authorized payment proof'}).click();await page.getByRole('img',{name:'Owner-recorded payment proof'}).waitFor();await page.getByRole('button',{name:'Close proof'}).click();
 await go('complaints');await page.getByRole('button',{name:'Raise Complaint',exact:true}).click();await page.getByLabel('Title',{exact:true}).fill('Bathroom tap leak');await page.getByLabel('Detailed description').fill('The bathroom tap leaks continuously.');await page.getByRole('button',{name:'Submit Complaint'}).click();await page.getByText('Complaint CMP-000001 submitted.').waitFor();
 await go('owner-complaints');await page.getByRole('button',{name:'View Details',exact:true}).click();await page.getByLabel('Owner response',{exact:true}).fill('Plumber will visit this afternoon.');await page.getByRole('button',{name:'Save response & status'}).click();await page.getByText('Complaint updated.').waitFor();
 await go('complaints');await page.getByRole('button',{name:'View Details',exact:true}).click();await page.getByText('Plumber will visit this afternoon.',{exact:true}).waitFor();
 foodMode='null';await page.goto('http://127.0.0.1:4183/tests/fixtures/tenant-dashboard.html?screen=food');await page.getByText('Your PG owner has not updated the food menu yet.').waitFor();
 foodMode='off';await page.reload();await page.getByText('Food service is not available at your PG.').waitFor();
 noStay=true;await page.reload();await page.getByText('Join a PG to view its daily food menu.').waitFor();
 assert.equal(errors.length,0,errors.join('\n'));
 assert(calls.some(c=>c.name==='payment-media-read-url'&&c.body.paymentId==='payment-1'));
 assert(!calls.some(c=>/rent.*(record|update|delete|correct|reverse)/.test(c.name)));
 console.log('Tenant browser checks passed: 32 mobile/desktop/theme layouts; bill and proof dialogs; tenant complaint submission, owner response and tenant history; food empty states. All external traffic intercepted.');
}finally{await browser?.close();await server.close();}
