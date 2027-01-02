import { test } from 'node:test'
import assert from 'node:assert/strict'
import { activityPushPreferences, activityPushWanted } from '../src/activityPushPreferences.ts'
import { endsOnServer, retireActivityPush } from '../src/activityPushPreferences.ts'
test('sign-out waits for an in-flight registration before removing server and gateway starts',async()=>{
 let finish!:()=>void
 const events:string[]=[]
 const pending=new Promise<void>(resolve=>{finish=()=>{events.push('registered');resolve()}})
 const retired=retireActivityPush(pending,async()=>{events.push('unregistered')},async()=>{events.push('gateway revoked')})
 await Promise.resolve();assert.deepEqual(events,[])
 finish();await retired
 assert.deepEqual(events,['registered','unregistered','gateway revoked'])
 const failed:string[]=[]
 await retireActivityPush(Promise.reject(new Error('registration failed')),async()=>{failed.push('server');throw new Error('offline')},async()=>{failed.push('gateway')})
 assert.deepEqual(failed,['server','gateway'],'a failed server cleanup still revokes the gateway capability')
})
test('medicine push-to-start remains registered when travel reminders are off',()=>{
 const p=activityPushPreferences(false,{on:true,names:false,kids:false})
 assert.equal(p.medications,true);assert.equal(p.leaveBy,false);assert.equal(activityPushWanted(p),true)
})
test('medicine preferences never infer opt-in or treat strings as booleans',()=>{
 assert.deepEqual(activityPushPreferences(true,undefined),{leaveBy:true,medications:false,medicationNames:false,kidDoses:false})
 assert.equal(activityPushWanted(activityPushPreferences(false,{on:'true',names:true,kids:true})),false)
 assert.deepEqual(activityPushPreferences(false,{on:false,names:true,kids:true}),{leaveBy:false,medications:false,medicationNames:false,kidDoses:false})
})
test('permission loss turns off both background starts; restored permission preserves explicit choices',()=>{
 const input={on:true,names:true,kids:true}
 assert.equal(activityPushWanted(activityPushPreferences(true,input,false)),false)
 assert.deepEqual(activityPushPreferences(false,input,true),{leaveBy:false,medications:true,medicationNames:true,kidDoses:true})
})

test('older servers retain travel registration without enabling medicine delivery; other failures are not masked',async()=>{
 const {registerActivityPush}=await import('../src/activityPushPreferences.ts')
 const calls:unknown[]=[];const token={kind:'start' as const,token:'obvious-fake'}
 const p=activityPushPreferences(false,{on:true})
 await registerActivityPush(token,p,async body=>{calls.push(body);if('preferences' in body)throw {status:400};return {push:true}},e=>(e as {status:number}).status===400)
 assert.equal(calls.length,2);assert.deepEqual(calls[1],token)
 let attempts=0
 await assert.rejects(registerActivityPush(token,p,async()=>{attempts++;throw new Error('temporary failure')},()=>false),/temporary failure/)
 assert.equal(attempts,1)
})
test('a server-started travel card can be ended on time before the page signs in',()=>{
 const at='2026-12-23T08:35:00Z'
 assert.equal(endsOnServer({kind:'update',token:'ab',activity:'school:2026-12-23:to:bus:08:30',endsAt:at}),true)
 assert.equal(endsOnServer({kind:'update',token:'ab',activity:'leaveBy:e1@2026-12-23T09:00:00.000Z',endsAt:at}),true)
 assert.equal(endsOnServer({kind:'update',token:'ab',activity:'event:e1',endsAt:at}),false,'events pair with their device\'s start token')
 assert.equal(endsOnServer({kind:'update',token:'ab',activity:'medication:x:private',endsAt:at}),false)
 assert.equal(endsOnServer({kind:'update',token:'ab',activity:'leaveBy:e1'}),false,'no end time, nothing to end')
 assert.equal(endsOnServer({kind:'start',token:'ab'}),false)
})

test('Live Activity push accepts legacy confirmation and retries explicit key mismatches', async () => {
 const {activityPushReady} = await import('../src/activityPushPreferences.ts')
 const encryption = {v:1 as const,k:'phone-key',p256dh:'point',auth:'secret'}
 assert.equal(activityPushReady({push:true,encryptionKeyId:'phone-key'},encryption),true)
 assert.equal(activityPushReady({push:true},encryption),true)
 assert.equal(activityPushReady({push:true,encryptionKeyId:'other-key'},encryption),false)
 assert.equal(activityPushReady({push:true,encryptionKeyId:null},encryption),false)
 assert.equal(activityPushReady({push:true,encryptionKeyId:null},null),true)
 assert.equal(activityPushReady({push:false,encryptionKeyId:'phone-key'},encryption),false)
})

test('capable devices negotiate with a one-card server before dropping event preferences', async () => {
 const {registerActivityPush} = await import('../src/activityPushPreferences.ts')
 const p = activityPushPreferences(true, {on:true,kids:true}, true, true, true)
 assert.equal(p.medicationPerPerson, true)
 assert.equal(activityPushPreferences(true, {on:true}, false, true, true).medicationPerPerson, undefined)
 const token = {kind:'start' as const, token:'obvious-fake'}
 const sent: unknown[] = []
 const accepted = await registerActivityPush(token, p, async body => {
   sent.push(body)
   if ((body.preferences as typeof p).medicationPerPerson) throw {status:400}
   return {push:true}
 }, error => (error as {status:number}).status === 400)
 assert.equal(accepted.medicationPerPerson, false)
 assert.deepEqual(sent, [{...token, preferences:p}, {...token, preferences:{events:true,leaveBy:true,medications:true,medicationNames:false,kidDoses:true}}])
})


test('key loss leaves the foreground medicine fallback and preserves other starts',async()=>{
 const {activityStartPreferences} = await import('../src/activityPushPreferences.ts')
 const p=activityPushPreferences(true,{on:true,names:true,kids:true},true,true,true)
 assert.deepEqual(activityStartPreferences(p,false,true),{events:true,leaveBy:true,medications:false,medicationNames:false,kidDoses:false})
 assert.equal(activityStartPreferences(p,true,false).medicationPerPerson,undefined)
 assert.equal(activityStartPreferences(p,true,true).medicationPerPerson,true)
})
