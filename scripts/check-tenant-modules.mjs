import {API} from 'typescript/unstable/sync';
import fs from 'node:fs';
import path from 'node:path';
const roots=['src/features/tenant-dashboard'].flatMap(dir=>fs.readdirSync(dir).filter(f=>/\.tsx?$/.test(f)).map(f=>path.resolve(dir,f)));
const api=new API();
try {
 const snapshot=api.updateSnapshot({openProjects:[path.resolve('tsconfig.json')]});
 const project=snapshot.getProject(path.resolve('tsconfig.json'));
 if(!project)throw new Error('TypeScript project unavailable');
 let count=0;
 for(const file of roots){const diagnostics=[...project.program.getSyntacticDiagnostics(file),...project.program.getSemanticDiagnostics(file)];for(const d of diagnostics){console.error(file,JSON.stringify(d));count++;}}
 if(count)process.exitCode=1;else console.log(`Focused TypeScript check passed for ${roots.length} tenant module files.`);
 snapshot.dispose();
} finally {api.close();}
