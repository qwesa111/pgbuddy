import assert from 'node:assert/strict';
import {createServer} from 'vite';
import react from '@vitejs/plugin-react';
import tailwind from '@tailwindcss/vite';
import {chromium} from '../node_modules/.m43-test-tools/node_modules/playwright-core/index.mjs';

// Isolated UI fixtures only; no hosted data or external requests.
const fixtures = {
  '/auth/AuthContext': `export const useAuth=()=>({user:{id:'layout-test',user_metadata:{}},profile:{full_name:'Layout Test Tenant'}});`,
  '/context/PGFinderContext': `export const usePGFinder=()=>({notifications:[],savedPropertyIds:[],properties:[]});`,
  '/features/expenses/expenseApi': `export const istToday=()=> '2026-12-19'; export const getExpenseSummary=async()=>{if(location.search.includes('expense-error'))throw Error('Expenses unavailable');return {totalExpensePaise:235000,transactionCount:5}};`,
  '/features/properties/propertyApi': `export const getPublicProperty=async()=>({photos:[],location:{locality:'Central District',city:'Bengaluru'}});`,
  '/features/onboarding/onboardingApi': `export const onboardingRead=async(name)=>name.includes('detail')?{media:[],stay:{terms:{sharingName:'2-Bed'}}}:{items:[{id:'request-1',createdAt:'2026-12-19',status:'PENDING'}]};`,
  '/features/rent/rentApi': `export const readTenantPhoto=async()=>'';`,
  '/features/tenant-dashboard/tenantDashboardApi': `const stay={id:'stay-1',onboarding_id:'request-1',property_id:'property-1',property_name:'Test Garden PG',room_number:'A-101',bed_code:'B',joining_date:'2026-05-10',stay_type:location.search.includes('daily')?'DAILY':'MONTHLY'};
    export const tenantDashboardApi={current:async()=>{await new Promise(r=>setTimeout(r,150));return location.search.includes('no-stay')?null:stay},summary:async()=>({outstanding:6500,billing_initialized:true,invoice_count:1}),bills:async()=>({items:[{period_start:'2026-12-01',period_end:'2026-12-31',original_due_date:'2026-12-22',final_payment_deadline:'2026-12-25',lifecycle_status:'ISSUED',payment_state:'UNPAID',deadline_state:'DUE_SOON',balance:6500}]}),food:async()=>({server_time:'2026-12-19T12:00:00Z',food:{food_available:true,menu_configuration_mode:'SAME_DAILY'},menu:['BREAKFAST','LUNCH','DINNER'].map(meal_type=>({meal_type,day_of_week:1,is_available:true,dishes:['Published menu item'],start_time:'07:30',end_time:'09:00'}))})};`
};
const server=await createServer({configFile:false,plugins:[{
 name:'isolated-home-fixtures',enforce:'pre',
 resolveId(source){const key=Object.keys(fixtures).find(k=>source.endsWith(k));if(key)return '\0fixture:'+key;if(source==='/home-layout-entry')return '\0home-layout-entry';},
 load(id){if(id.startsWith('\0fixture:'))return fixtures[id.slice(9)];if(id==='\0home-layout-entry')return `import React from 'react';import{createRoot}from'react-dom/client';import{MemoryRouter,Routes,Route}from'react-router-dom';import{TenantHomePage}from'/src/pages/tenant/TenantHomePage.tsx';import{TenantLayout}from'/src/layouts/TenantLayout.tsx';import'/src/index.css';import'/src/tenant.css';document.documentElement.classList.toggle('dark',location.search.includes('dark'));createRoot(document.getElementById('root')).render(React.createElement(MemoryRouter,{initialEntries:['/tenant/home']},React.createElement(Routes,null,React.createElement(Route,{path:'/tenant',element:React.createElement(TenantLayout)},React.createElement(Route,{path:'home',element:React.createElement(TenantHomePage)}),React.createElement(Route,{path:'more',element:React.createElement('p',null,'All services destination')})))));`;},
 configureServer(server){server.middlewares.use('/home-layout',(_req,res)=>{res.setHeader('Content-Type','text/html');res.end('<html><head><meta name="viewport" content="width=device-width,initial-scale=1" /></head><body><div id="root"></div><script type="module">import RefreshRuntime from "/@react-refresh"; RefreshRuntime.injectIntoGlobalHook(window); window.$RefreshReg$=()=>{};window.$RefreshSig$=()=>type=>type;window.__vite_plugin_react_preamble_installed__=true;</script><script type="module" src="/home-layout-entry"></script></body></html>');});}
},react(),tailwind()],server:{host:'127.0.0.1',port:4187,strictPort:true}});
let browser;
try {
 await server.listen();
 browser=await chromium.launch({executablePath:'C:/Program Files/Google/Chrome/Application/chrome.exe',headless:true});
 const page=await browser.newPage();const errors=[];page.on('pageerror',e=>errors.push(e.message));
 await page.route('**/*',route=>new URL(route.request().url()).hostname==='127.0.0.1'?route.continue():route.abort());
 for(const width of [320,360,390,430,768,1280])for(const mode of ['active','no-stay','daily'])for(const theme of ['light','dark']){
  await page.setViewportSize({width,height:844});await page.goto(`http://127.0.0.1:4187/home-layout?${mode}&${theme}`);
  await page.locator(mode==='no-stay'?'.tenant-home-discovery-card':'.tenant-home-stay-summary').waitFor();
  await page.getByText('5 transactions',{exact:true}).waitFor();
  const geometry=await page.evaluate(()=>{
   const rect=s=>document.querySelector(s)?.getBoundingClientRect();
   const cards=[...document.querySelectorAll('.tenant-home-finance-card')].map(e=>e.getBoundingClientRect());
   const amounts=[...document.querySelectorAll('.tenant-home-finance-amount')].map(e=>e.getBoundingClientRect().top);
   const tiles=[...document.querySelectorAll('.tenant-home-action')].map(e=>e.getBoundingClientRect());
   return {overflow:document.documentElement.scrollWidth>innerWidth || [...document.querySelectorAll('.tenant-home-finance-card,.tenant-home-action,.tenant-home-meal')].some(e=>e.scrollWidth>e.clientWidth),cardHeights:cards.map(r=>r.height),amounts,tiles:tiles.map(r=>({top:r.top,height:r.height})),foodTop:rect('.tenant-home-food-card')?.top,quickBottom:rect('.tenant-home-actions-grid')?.bottom};
  });
  assert(!geometry.overflow,`overflow: ${width}/${mode}/${theme}`);
  assert.equal(geometry.cardHeights[0],geometry.cardHeights[1],'Equal financial card heights');
  if(mode!=='no-stay')assert.equal(geometry.amounts[0],geometry.amounts[1],'Aligned financial amounts');
  assert.equal(geometry.tiles.length,8);assert.equal(new Set(geometry.tiles.map(r=>r.top)).size,2);assert.equal(new Set(geometry.tiles.map(r=>r.height)).size,1);
  if(mode==='no-stay'){assert.equal(await page.locator('.tenant-home-property-card,.tenant-home-stay-summary,.tenant-home-rent-card,.tenant-home-food-card').count(),0);}else assert(geometry.foodTop>=geometry.quickBottom);
  if(width===390&&theme==='light'&&mode!=='daily')await page.screenshot({path:`design-review/tenant-home-redesign-${mode}.png`,fullPage:true});
 }
 await page.setViewportSize({width:390,height:844});await page.goto('http://127.0.0.1:4187/home-layout?active');
 await page.locator('.tenant-home-meal').last().waitFor();
 await page.locator('.tenant-main').evaluate(e=>{e.scrollTop=e.scrollHeight;});
 assert(await page.evaluate(()=>document.querySelector('.tenant-home-meal:last-child').getBoundingClientRect().bottom<=document.querySelector('.tenant-bottom').getBoundingClientRect().top),'Food remains reachable above navigation');
 await page.getByRole('button',{name:'Edit',exact:true}).click();
 await page.getByLabel('Saved PGs',{exact:true}).check();
 await page.reload();await page.locator('.tenant-home-action').first().waitFor();
 assert.equal(await page.locator('.tenant-home-action-label').first().textContent(),'Saved PGs','Saved customization survives reload');
 await page.setViewportSize({width:390,height:844});await page.goto('http://127.0.0.1:4187/home-layout?expense-error');await page.getByText('Expenses unavailable').waitFor();assert.equal(await page.getByText('No expenses recorded this month').count(),0);
 await page.locator('.tenant-home-more-action').click();await page.getByText('All services destination').waitFor();
 assert.deepEqual(errors,[]);console.log('Passed 36 isolated home layouts: active/no-stay/daily, 320-1280px, light/dark; equal cards and amounts; 4x2 tiles; food order; expense error and More navigation.');
}finally{await browser?.close();await server.close();}
