import {z} from 'zod';
import {findGateway,limitedResponse,type FindGateway} from './partner-gateway.ts';

export type MemoryVector={
  id:string;values:number[];
  metadata:{owner:string;project:string;passage:string;source:string;version:string;checked:number};
};
export type MemoryMatch={id:string;score:number};
export type MemoryIndex={
  embed:(text:string,type:'passage'|'query',signal:AbortSignal)=>Promise<number[]>;
  upsert:(vector:MemoryVector,signal:AbortSignal)=>Promise<void>;
  query:(values:number[],projects:string[],passages:string[],signal:AbortSignal)=>Promise<MemoryMatch[]>;
  remove:(ids:string[],signal:AbortSignal)=>Promise<void>;
  contains:(ids:string[],signal:AbortSignal)=>Promise<Set<string>>;
};
export type MemoryConnector=(selector:string,index:string,namespace:string)=>Promise<MemoryIndex>;
export type IndexReceipts=Pick<MemoryIndex,'remove'|'contains'>;
export type DocumentIndex=IndexReceipts & {
  upsertDocument:(id:string,text:string,metadata:MemoryVector['metadata'],signal:AbortSignal)=>Promise<void>;
  searchDocuments:(query:string,projects:string[],passages:string[],signal:AbortSignal)=>Promise<MemoryMatch[]>;
};
export type DocumentConnector=(selector:string,index:string,namespace:string)=>Promise<DocumentIndex>;
const vector=z.array(z.number().finite()).length(1024);
const matched=z.object({id:z.string().max(96),score:z.number().finite()});
const method='POST';

function indexPath(index:string,namespace:string) {
  if(!/^[a-z0-9][a-z0-9-]{0,43}[a-z0-9]$/.test(index)||!/^carry-[A-Za-z0-9_-]{43}$/.test(namespace))
    throw Error('Memory binding unavailable.');
  return '/indexes/'+index;
}

function scope(namespace:string,projects:string[],passages:string[]) {
  if(!projects.length||!passages.length)throw Error('No allowed passages.');
  return {owner:{$eq:namespace},project:{$in:projects},passage:{$in:passages}};
}

// A document index can look like a legacy dense index to the older
// control plane. Never infer the index type by retrying a failed write.
export const gatewayDocuments=(discover:FindGateway=findGateway,send:typeof fetch=fetch):DocumentConnector=>
  async(selector,index,namespace)=>{
    const path=indexPath(index,namespace)+'/namespaces/'+namespace+'/documents/';
    const root=await discover('pinecone',selector);
    async function post(endpoint:string,body:unknown,signal:AbortSignal):Promise<unknown> {
      const response=await send(root+path+endpoint,{method,cache:'no-store',redirect:'error',
        headers:{'Content-Type':'application/json','X-Pinecone-Api-Version':'2026-10'},
        signal,body:JSON.stringify(body)});
      if(endpoint==='delete'&&response.status===202) {
        // Acceptance alone cannot establish absence. checkRows always
        // checks the same IDs with a separate fetch before retiring them.
        await response.body?.cancel();
        return;
      }
      return JSON.parse((await limitedResponse(response,256_000)).toString('utf8'));
    }
    return {
      async upsertDocument(id,text,metadata,signal) {
        if(metadata.owner!==namespace||!text.trim())throw Error('Invalid document scope.');
        const data=await post('upsert',{documents:[{_id:id,chunk_text:text,...metadata}]},signal);
        z.object({upserted_count:z.literal(1)}).parse(data);
      },
      async searchDocuments(query,projects,passages,signal) {
        const data=await post('search',{
          top_k:20,include_fields:[],filter:scope(namespace,projects,passages),
          score_by:[{type:'embed',fields:['chunk_text'],query}],
        },signal);
        const match=z.object({_id:matched.shape.id,_score:matched.shape.score});
        const result=z.object({namespace:z.literal(namespace),matches:z.array(match).max(20)}).parse(data);
        return result.matches.map(m=>({id:m._id,score:m._score}));
      },
      async remove(ids,signal) {
        if(ids.length)await post('delete',{ids},signal);
      },
      async contains(ids,signal) {
        if(!ids.length)return new Set();
        const data=await post('fetch',{ids,include_fields:['owner']},signal);
        const {documents}=z.object({namespace:z.literal(namespace),documents:z.record(z.string(),
          z.object({_id:z.string(),owner:z.literal(namespace)}))}).parse(data);
        const found=new Set<string>();
        for(const [key,record] of Object.entries(documents)) {
          if(!ids.includes(key)||key!==record._id)throw Error('Unexpected document receipt.');
          found.add(key);
        }
        return found;
      },
    };
  };

export const gatewayMemory=(discover:FindGateway=findGateway,send:typeof fetch=fetch):MemoryConnector=>
  async(selector,index,namespace)=>{
    const path=indexPath(index,namespace),root=await discover('pinecone',selector);
    async function post(endpoint:string,signal:AbortSignal,body?:unknown):Promise<unknown> {
      const response=await send(root+endpoint,{method:body===undefined?'GET':method,cache:'no-store',redirect:'error',
        headers:{'Content-Type':'application/json','X-Pinecone-Api-Version':'2025-10'},signal,
        body:body===undefined?undefined:JSON.stringify(body)});
      return JSON.parse((await limitedResponse(response,2_000_000)).toString('utf8'));
    }
    return {
      async embed(text,type,signal) {
        const response=await post('/embed',signal,{model:'llama-text-embed-v2',
          parameters:{input_type:type,truncate:'NONE'},inputs:[{text}]});
        return z.object({data:z.array(z.object({values:vector})).length(1)}).parse(response).data[0].values;
      },
      async upsert(v,signal) {
        const result=await post(path+'/vectors/upsert',signal,{namespace,vectors:[v]});
        z.object({upsertedCount:z.literal(1)}).parse(result);
      },
      async query(values,projects,passages,signal) {
        const response=await post(path+'/query',signal,{
          namespace,vector:values,topK:20,includeValues:false,includeMetadata:false,
          filter:scope(namespace,projects,passages),
        });
        return z.object({matches:z.array(matched).max(20)}).parse(response).matches;
      },
      async remove(ids,signal) {
        if(!ids.length)return;
        await post(path+'/vectors/delete',signal,{ids,namespace});
      },
      async contains(ids,signal) {
        if(!ids.length)return new Set();
        const qs=new URLSearchParams({namespace});
        for(const id of ids)qs.append('ids',id);
        const response=await post(path+'/vectors/fetch?'+qs,signal);
        const {vectors}=z.object({vectors:z.record(z.string(),z.unknown())}).parse(response);
        return new Set(Object.keys(vectors).filter(id=>ids.includes(id)));
      },
    };
  };
