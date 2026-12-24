import {createBackend} from '../backend/server.mjs';
const app=createBackend({hostToken:'test-publisher-key-with-enough-characters'});
app.server.listen(0,'127.0.0.1',()=>console.log(JSON.stringify({backend:'http://127.0.0.1:'+app.server.address().port})));
process.on('SIGTERM',async()=>{await app.close();process.exit(0);});
