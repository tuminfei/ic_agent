// Independent encoding of the v1_chat projection from test/fixtures/ai/llm.did.
import { IDL as I } from '@icp-sdk/core/candid';
const text = I.Text;
const argument = I.Record({name: text, value: text});
const call = I.Record({id: text, function: I.Record({name: text, arguments: I.Vec(argument)})});
const assistant = I.Record({content: I.Opt(text), tool_calls: I.Vec(call)});
const content = I.Record({content: text});
const message = I.Variant({user: content, system: content, assistant,
  tool: I.Record({content: text, tool_call_id: text})});
const property = I.Record({enum: I.Opt(I.Vec(text)), type: text, description: I.Opt(text)});
const param = I.Record({type: text, properties: I.Opt(I.Vec(property)), required: I.Opt(I.Vec(text))});
const tool = I.Variant({function: I.Record({name: text, description: I.Opt(text), parameters: I.Opt(I.Vec(param))})});
const request = I.Record({messages: I.Vec(message), model: text, tools: I.Opt(I.Vec(tool))});
const reply = I.Record({message: assistant});
const part = {content: [], tool_calls: [{id: '1', function: {name: 'weather', arguments: [{name:'city', value:'上海'}]}}]};
const user = {user:{content:'天气？'}};
const messages = [user, {assistant:part}, {tool:{tool_call_id:'1',content:'晴'}}];
const tools = [[{function:{name:'weather', description:[], parameters:[[{type:'object',properties:[],required:[]}]]}}]];
const vectors = [[], [[]], tools].map(t => [request, {model:'mock', messages, tools:t}]);
vectors.push([reply, {message: part}], [reply,{message:{content:['晴'],tool_calls:[]}}]);
console.log(JSON.stringify(vectors.map(([type,value],i) => ({
  side:i<3?'request':'reply', value, hex:Buffer.from(I.encode([type],[value])).toString('hex')
})), null, 2));
