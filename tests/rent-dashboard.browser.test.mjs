import assert from 'node:assert/strict';
import { createServer } from 'vite';
import react from '@vitejs/plugin-react';
import tailwind from '@tailwindcss/vite';
import { chromium } from '../node_modules/.m43-test-tools/node_modules/playwright-core/index.mjs';
// Fixtures exist only in this isolated test server; production uses authorized RPCs.
const fixtures = {
 '/pages/owner/useOwnerDashboard': `import {useState,useCallback} from 'react';export function useOwnerDashboard(){const [id,select]=useState('pg-1');const approved=[{id:'pg-1',name:'Layout Test PG',code:'PG-TEST-001'},{id:'pg-2',name:'Second Test PG',code:'PG-TEST-002'}];return {selected:approved.find(p=>p.id===id),approved,loading:false,error:'',select,page:0,total:2,retry(){},setPage(){}}}`,
 '/features/rent/PaymentHistoryDialogs': `export const PaymentCorrectionDialog=()=>null;export const PaymentDetailsDialog=()=>null;export const downloadPaymentReceipt=async()=>{};`,
 '/features/rent/PaymentProofCamera': `export const PaymentProofCamera=()=>null;`,
 '/features/rent/rentApi': `
 const card={stay_id:'stay-1',property_id:'pg-1',tenant_name:'Long Tenant Name For Layout Testing',room_number:'105',bed_code:'105-A',photo_media_id:null,stay_type:'DAILY',stay_status:'ACTIVE',base_rent:1000,agreed_rent:1000,period_rent:12000,period_paid:2000,period_outstanding:10000,previous_arrears:500,total_outstanding:10500,payment_state:'PARTIAL',primary_status:'OVERDUE',deadline_state:'OVERDUE',overdue_days:4,oldest_unpaid_due:'2026-12-15',oldest_unpaid_deadline:'2026-12-20',checkout_overdue_days:3,unpaid_invoice_ids:['i'],billing_state:null,invoice_number:'INV-TEST',chargeable_days:12};
 export async function rentSummaryV2(){if(location.search.includes('api-error'))throw Error('Rent service unavailable');return {status_contract_version:1,expected_rent:12000,allocated_rent:2000,outstanding_rent:10000,collection_percentage:16.67,active_tenant_count:12,paid_tenant_count:2,due_soon_tenant_count:3,overdue_tenant_count:4,partial_tenant_count:2,unpaid_tenant_count:1};}
 export async function rentCardsV2(property,start,end,search,status,options){window.rentCalls??=[];window.rentCalls.push({property,start,end,search,status,options});return {items:search?[]:[{...card,property_id:property}],total:search?0:12,counts:{},facets:{floors:[],rooms:[]}};}
 export const readTenantPhoto=async()=>'';
 export const paymentHistoryV2=async()=>({items:[],total:0,summary:{received:0,paymentCount:0,correctedCount:0},facets:{floors:[],rooms:[]}});
 export const commenceBilling=async()=>{};export const generateEligibleInvoices=async()=>({});export const getBillingSettings=async()=>({});export const previewPayment=async()=>({});export const previewBillingAgreement=async()=>({});export const receiptDetailsV2=async()=>({});export const recordPayment=async()=>({});export const saveBillingSettings=async()=>({});export const preparePaymentProof=async()=>({});export const uploadPaymentProof=async()=>({});export const cleanupPaymentProof=async()=>({});export const rentTenantDetails=async()=>({});`
};
const server=await createServer({configFile:false,plugins:[{
 name:'isolated-rent-fixtures',enforce:'pre',
 resolveId(source){const resolved=source.startsWith('./')?'/features/rent/'+source.slice(2):source;const key=Object.keys(fixtures).find(k=>resolved.endsWith(k));if(key)return '\0fixture:'+key;if(source==='/rent-test-entry')return '\0rent-test-entry';},
 load(id){if(id.startsWith('\0fixture:'))return fixtures[id.slice(9)];if(id==='\0rent-test-entry')return `import React from 'react';import{createRoot}from'react-dom/client';import{MemoryRouter}from'react-router-dom';import{RentManagementPage}from'/src/features/rent/RentManagementPage.tsx';import'/src/index.css';document.documentElement.classList.toggle('dark',location.search.includes('dark'));createRoot(document.getElementById('root')).render(React.createElement(MemoryRouter,null,React.createElement(RentManagementPage)));`;},
 configureServer(server){server.middlewares.use('/rent-test',(_req,res)=>{res.setHeader('Content-Type','text/html');res.end('<html><head><meta name="viewport" content="width=device-width,initial-scale=1" /></head><body><div id="root"></div><script type="module">import RefreshRuntime from "/@react-refresh"; RefreshRuntime.injectIntoGlobalHook(window); window.$RefreshReg$=()=>{};window.$RefreshSig$=()=>type=>type;window.__vite_plugin_react_preamble_installed__=true;</script><script type="module" src="/rent-test-entry"></script></body></html>');});}
},react(),tailwind()],server:{host:'127.0.0.1',port:4191,strictPort:true}});
let browser;
try {
 await server.listen();browser=await chromium.launch({executablePath:'C:/Program Files/Google/Chrome/Application/chrome.exe',headless:true});
 const page=await browser.newPage();const errors=[];page.on('pageerror',error=>errors.push(error.message));
 await page.route('**/*',route=>new URL(route.request().url()).hostname==='127.0.0.1'?route.continue():route.abort());
 for(const width of [360,375,390,412,430,900,1280])for(const theme of ['light','dark']){
  await page.setViewportSize({width,height:844});await page.goto(`http://127.0.0.1:4191/rent-test?${theme}`);
  await page.locator('.rent-finance-tenant-card').waitFor();
  const geometry=await page.evaluate(()=>({overflow:document.documentElement.scrollWidth>innerWidth,tiles:document.querySelectorAll('.rent-kpi').length,counters:document.querySelectorAll('.rent-finance-status-grid button').length,counterRows:new Set([...document.querySelectorAll('.rent-finance-status-grid button')].map(el=>el.getBoundingClientRect().top)).size,padding:parseFloat(getComputedStyle(document.querySelector('.rent-finance-page')).paddingBottom)}));
  assert.equal(geometry.overflow,false,`${width}/${theme} overflow`);assert.equal(geometry.tiles,4);assert.equal(geometry.counters,5);assert.equal(geometry.counterRows,1);assert(geometry.padding>=96);
 }
 await page.getByRole('button',{name:'Unpaid',exact:false}).click();await page.waitForFunction(()=>window.rentCalls.at(-1).status==='UNPAID');
 await page.getByRole('button',{name:'Clear status filter'}).click();
 await page.getByRole('button',{name:'Next',exact:true}).click();await page.waitForFunction(()=>window.rentCalls.at(-1).options.offset===10);
 await page.getByRole('combobox',{name:'Property',exact:true}).selectOption('pg-2');await page.waitForFunction(()=>window.rentCalls.at(-1).property==='pg-2'&&window.rentCalls.at(-1).options.offset===0);
 await page.getByLabel('Month and year').fill('2026-11');await page.waitForFunction(()=>window.rentCalls.at(-1).start==='2026-11-01');
 await page.getByRole('textbox',{name:'Search tenants by name, room or bed'}).fill('no match');await page.getByText('No search results.',{exact:true}).waitFor();
 await page.goto('http://127.0.0.1:4191/rent-test?api-error');await page.getByRole('alert').waitFor();assert.equal(await page.locator('.rent-kpi').count(),0);assert.equal(await page.getByRole('button',{name:'Retry',exact:true}).count(),1);
 assert.deepEqual(errors,[]);console.log('Isolated browser: seven widths, light/dark, five counters, overflow, safe padding, status/property/month/search/pagination and API error states passed.');
} finally {await browser?.close();await server.close();}
