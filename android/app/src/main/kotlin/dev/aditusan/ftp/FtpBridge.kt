package dev.aditusan.ftp

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.webkit.*
import android.os.*
import android.provider.DocumentsContract as D
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import io.flutter.plugin.common.*
import java.io.*
import java.security.KeyStore
import java.util.concurrent.Executors
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

class FtpBridge(private val app: FtpApplication, messenger: BinaryMessenger) {
    companion object { const val PICK_FOLDER = 7401; private const val KEY = "ftp_settings" }
    val channel = MethodChannel(messenger, "dev.aditusan.ftp/platform")
    var activity: Activity? = null
    private var picker: MethodChannel.Result? = null
    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor()
    private val resolver get() = app.contentResolver
    private val reads = mutableMapOf<Int, FileInputStream>()
    private val writes = mutableMapOf<Int, FileOutputStream>()
    private var sequence = 0
    @Volatile private var tunnelPid = 0
    private var peerView: WebView? = null
    init { channel.setMethodCallHandler { call, result -> handle(call, result) } }

    private fun key(): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getKey(KEY, null) as? SecretKey)?.let { return it }
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES,"AndroidKeyStore").apply {
            init(KeyGenParameterSpec.Builder(KEY,KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build())
        }.generateKey()
    }
    private fun save(json: String) {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE,key())
        val bytes = cipher.iv + cipher.doFinal(json.toByteArray(Charsets.UTF_8))
        check(app.getSharedPreferences(KEY,0).edit().putString("data",Base64.encodeToString(bytes,Base64.NO_WRAP)).commit())
    }
    private fun load(): String? {
        val saved = app.getSharedPreferences(KEY,0).getString("data",null) ?: return null
        val bytes = Base64.decode(saved,Base64.NO_WRAP)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE,key(),GCMParameterSpec(128,bytes.copyOfRange(0,12)))
        return String(cipher.doFinal(bytes.copyOfRange(12,bytes.size)),Charsets.UTF_8)
    }
    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        if (call.method == "startPeerHost") {
            try {
                val url=call.argument<String>("url") ?: error("Host URL required")
                val uri=Uri.parse(url)
                check(uri.scheme=="http" && uri.host=="127.0.0.1" && uri.port>0)
                stopPeerHost()
                peerView=WebView(app).apply {
                    settings.javaScriptEnabled=true
                    settings.domStorageEnabled=false
                    settings.allowFileAccess=false
                    settings.allowContentAccess=false
                    settings.mixedContentMode=WebSettings.MIXED_CONTENT_NEVER_ALLOW
                    webViewClient=object: WebViewClient() {
                        override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
                            return request.url.scheme!="http" || request.url.host!="127.0.0.1" || request.url.port!=uri.port
                        }
                        override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
                            main.post { stopPeerHost();channel.invokeMethod("peerEngineStopped",null) }
                            return true
                        }
                    }
                    loadUrl(url)
                }
                result.success(null)
            } catch (_:Exception) { result.error("peer","System WebView could not start WebRTC",null) }
            return
        }
        if(call.method=="stopPeerHost") { stopPeerHost();result.success(null);return }

        if (call.method == "pickFolder") {
            val host = activity
            if (host == null || picker != null) { result.error("picker","Folder picker unavailable",null);return }
            picker = result
            try { host.startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                    Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION or Intent.FLAG_GRANT_PREFIX_URI_PERMISSION)
            },PICK_FOLDER) } catch (_:Exception) { picker=null;result.error("picker","No folder picker is installed",null) }
            return
        }
        if (call.method == "keepRunning") {
            try {
                if (call.argument<Boolean>("running") == true) {
                    val host=activity ?: error("Open the app to start sharing")
                    if (Build.VERSION.SDK_INT>=33 && host.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS)!=PackageManager.PERMISSION_GRANTED) {
                        host.requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS),7402)
                    }
                    app.startForegroundService(Intent(app,ServerService::class.java))
                } else { app.stopService(Intent(app,ServerService::class.java)) }
                result.success(null)
            } catch (_:Exception) { result.error("service","Open the app to start the server",null) }
            return
        }
        worker.execute {
            try {
                val value: Any? = when(call.method) {
                    "loadSettings" -> load()
                    "saveSettings" -> { save(call.argument<String>("json")!!);null }
                    "getNetworkAddresses" -> {
                        val manager=app.getSystemService(android.net.ConnectivityManager::class.java)
                        val active=manager.activeNetwork?.let { manager.getLinkProperties(it) }?.interfaceName
                        java.net.NetworkInterface.getNetworkInterfaces().toList().filter { it.isUp && !it.isLoopback }.flatMap { net ->
                            val virtual=net.isVirtual || listOf("tun","tap","veth","dummy").any { net.name.startsWith(it) }
                            val kind=if(net.name.startsWith("wlan")||net.name.startsWith("wifi"))"wifi" else if(net.name.startsWith("eth"))"ethernet" else "network"
                            net.inetAddresses.toList().filterIsInstance<java.net.Inet4Address>().mapNotNull { ip ->
                                ip.hostAddress?.let { mapOf("address" to it,"name" to (net.displayName?:net.name),"kind" to kind,"gateway" to (net.name==active),"virtual" to virtual) }
                            }
                        }
                    }
                    "getAddresses" -> java.net.NetworkInterface.getNetworkInterfaces().toList().filter { it.isUp && !it.isLoopback }
                        .flatMap { it.inetAddresses.toList() }.filterIsInstance<java.net.Inet4Address>().map { it.hostAddress }.filterNotNull()
                    "getTunnelLaunch" -> tunnelLaunch()
                    "registerTunnelProcess" -> { tunnelPid=call.argument<Int>("pid")!!;null }
                    "unregisterTunnelProcess" -> { if(tunnelPid==call.argument<Int>("pid"))tunnelPid=0;null }
                    else -> storage(call)
                }
                main.post { result.success(value) }
            } catch (error:Exception) { main.post {
                if(call.method=="getTunnelLaunch")result.error("tunnel",error.message?:"Tunnel connector unavailable",null)
                else result.error("storage","Folder unavailable or this operation is not supported by the storage provider",null)
            } }
        }
    }
    private fun tunnelLaunch(): Map<String,Any> {
        val directory=File(app.filesDir,"tunnel").apply { mkdirs() }
        val executable=File(app.applicationInfo.nativeLibraryDir,"libcloudflared.so")
        check(executable.isFile && executable.canExecute()){ "Tunnel executable is unavailable for this ABI" }
        val config=File(directory,"empty.yml").apply { writeText("{}\n") }
        val certificates=File(directory,"system-ca.pem")
        val store=KeyStore.getInstance("AndroidCAStore").apply { load(null) }
        certificates.bufferedWriter().use { output ->
            for(alias in store.aliases().toList()){
                if(!alias.startsWith("system:"))continue
                val cert=store.getCertificate(alias)?:continue
                output.append("-----BEGIN CERTIFICATE-----\n")
                output.append(Base64.encodeToString(cert.encoded,Base64.NO_WRAP).chunked(64).joinToString("\n"))
                output.append("\n-----END CERTIFICATE-----\n")
            }
        }
        check(certificates.length()>0)
        val network=app.getSystemService(android.net.ConnectivityManager::class.java)
        val dns=network.activeNetwork?.let { network.getLinkProperties(it) }?.dnsServers.orEmpty().mapNotNull {
            val ip=it.hostAddress?:return@mapNotNull null
            if(ip.contains(':'))"[$ip]:53" else "$ip:53"
        }.joinToString(",")
        return mapOf("executable" to executable.absolutePath,"directory" to directory.absolutePath,
            "config" to config.absolutePath,"environment" to mapOf("SSL_CERT_FILE" to certificates.absolutePath,"FTP_TUNNEL_DNS" to dns))
    }
    fun stopPeerHost() {
        if(Looper.myLooper()!=Looper.getMainLooper()){ main.post { stopPeerHost() };return }
        val view=peerView;peerView=null
        view?.stopLoading();view?.loadUrl("about:blank");view?.destroy()
    }
    fun stopTunnelProcess() {
        val pid=tunnelPid;tunnelPid=0
        if(pid<=0)return
        try {
            val cmd=File("/proc/$pid/cmdline").readText()
            if(cmd.startsWith(app.applicationInfo.nativeLibraryDir+"/libcloudflared.so"))android.os.Process.killProcess(pid)
        } catch (_:Exception) { /* process already stopped */ }
    }
    fun folderResult(code: Int, data: Intent?) {
        val result=picker ?: return
        picker=null
        if(code!=Activity.RESULT_OK || data?.data==null){result.success(null);return}
        try {
            val uri=data.data!!
            val flags=data.flags and (Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
            resolver.takePersistableUriPermission(uri,flags)
            val root=D.buildDocumentUriUsingTree(uri,D.getTreeDocumentId(uri))
            val m=metadata(root) ?: error("Folder not found")
            val id=D.getTreeDocumentId(uri)
            val label=if(id.startsWith("primary:"))"Internal storage / "+id.removePrefix("primary:") else "${m["name"]} · $id"
            result.success(mapOf("location" to uri.toString(),"name" to m["name"],"label" to label,
                "writable" to (flags and Intent.FLAG_GRANT_WRITE_URI_PERMISSION != 0)))
        } catch (_:Exception) { result.error("picker","Could not retain access to this folder",null) }
    }
    private val columns=arrayOf(D.Document.COLUMN_DOCUMENT_ID,D.Document.COLUMN_DISPLAY_NAME,D.Document.COLUMN_MIME_TYPE,D.Document.COLUMN_SIZE,D.Document.COLUMN_LAST_MODIFIED)
    private fun metadata(uri: Uri): Map<String,Any>? = resolver.query(uri,columns,null,null,null)?.use { c ->
        if(!c.moveToFirst())null else mapOf("name" to (c.getString(1)?:"Shared"),"directory" to (c.getString(2)==D.Document.MIME_TYPE_DIR),
            "size" to (if(c.isNull(3))0L else c.getLong(3)),"modified" to (if(c.isNull(4))0L else c.getLong(4)))
    }
    private fun children(tree: Uri,parent: Uri): List<Pair<Uri,Map<String,Any>>> {
        val uri=D.buildChildDocumentsUriUsingTree(tree,D.getDocumentId(parent))
        return resolver.query(uri,columns,null,null,null)?.use { c ->
            val all=mutableListOf<Pair<Uri,Map<String,Any>>>()
            while(c.moveToNext()){
                val name=c.getString(1)?:continue
                if(name.any { it=='/' || it=='\\' || it.code<32 || it.code==127 })continue
                all.add(D.buildDocumentUriUsingTree(tree,c.getString(0)) to mapOf("name" to name,"directory" to (c.getString(2)==D.Document.MIME_TYPE_DIR),
                    "size" to (if(c.isNull(3))0L else c.getLong(3)),"modified" to (if(c.isNull(4))0L else c.getLong(4))))
            }
            all
        } ?: error("Could not read folder")
    }
    private fun segments(path: String): List<String> = path.split('/').filter { it.isNotEmpty() }.also { parts ->
        check(parts.none { p->p=="."||p==".."||p.any { it=='\\'||it==':'||it.code<32||it.code==127 } })
    }
    private fun resolve(tree: Uri,path: String): Uri? {
        var current=D.buildDocumentUriUsingTree(tree,D.getTreeDocumentId(tree))
        for(part in segments(path))current=children(tree,current).firstOrNull { it.second["name"]==part }?.first ?: return null
        return current
    }
    private fun parent(tree: Uri,path: String): Pair<Uri,String> {
        val parts=segments(path);check(parts.isNotEmpty())
        return (resolve(tree,parts.dropLast(1).joinToString("/")) ?: error("Parent not found")) to parts.last()
    }
    private fun storage(call:MethodCall):Any? {
        // Always release a transfer handle, even after its external grant is revoked.
        if(call.method=="readClose"){reads.remove(call.argument<Int>("id"))?.close();return null}
        if(call.method=="writeClose"){writes.remove(call.argument<Int>("id"))?.close();return null}
        val tree=Uri.parse(call.argument<String>("tree")?:error("No location"))
        check(resolver.persistedUriPermissions.any { it.uri==tree && it.isReadPermission })
        val path=call.argument<String>("path")?:""
        return when(call.method){
            "stat" -> resolve(tree,path)?.let { metadata(it) }
            "list" -> children(tree,resolve(tree,path)?:error("Folder not found")).map { it.second }
            "readOpen" -> {
                val uri=resolve(tree,path)?:error("File not found")
                val descriptor=resolver.openFileDescriptor(uri,"r")?:error("File unavailable")
                val stream=ParcelFileDescriptor.AutoCloseInputStream(descriptor)
                try {
                    var remaining=call.argument<Number>("offset")?.toLong()?:0L
                    try { stream.channel.position(remaining);remaining=0 } catch (_:IOException) {}
                    while(remaining>0){val skipped=stream.skip(remaining);if(skipped<=0)error("Cannot seek file");remaining-=skipped}
                    val id=++sequence;reads[id]=stream;id
                } catch(e:Exception){stream.close();throw e}
            }
            "readChunk" -> {
                val stream=reads[call.argument<Int>("id")]?:error("Transfer closed")
                val bytes=ByteArray(65536);val count=stream.read(bytes);if(count<0)null else bytes.copyOf(count)
            }
            "readClose" -> { reads.remove(call.argument<Int>("id"))?.close();null }
            "writeOpen" -> {
                var uri=resolve(tree,path)
                if(uri==null){val (p,name)=parent(tree,path);uri=D.createDocument(resolver,p,"application/octet-stream",name)?:error("Cannot create file")}
                check(metadata(uri)?.get("directory")==false)
                val append=call.argument<Boolean>("append")==true
                val offset=call.argument<Number>("offset")?.toLong()?:0L
                val mode=if(append)"wa" else if(offset>0)"rw" else "rwt"
                val descriptor=resolver.openFileDescriptor(uri,mode)?:error("Cannot open file")
                val stream=ParcelFileDescriptor.AutoCloseOutputStream(descriptor)
                try {
                    if(offset>0&&!append)stream.channel.position(offset)
                    val id=++sequence;writes[id]=stream;id
                } catch(e:Exception){stream.close();throw e}
            }
            "writeChunk" -> { (writes[call.argument<Int>("id")]?:error("Transfer closed")).write(call.argument<ByteArray>("bytes")!!);null }
            "writeClose" -> { writes.remove(call.argument<Int>("id"))?.close();null }
            "mkdir" -> {
                check(resolve(tree,path)==null);val (p,name)=parent(tree,path)
                check(D.createDocument(resolver,p,D.Document.MIME_TYPE_DIR,name)!=null);null
            }
            "delete" -> {
                check(segments(path).isNotEmpty());val uri=resolve(tree,path)?:error("Not found")
                val directory=call.argument<Boolean>("directory")==true
                check(metadata(uri)?.get("directory")==directory)
                if(directory)check(children(tree,uri).isEmpty())
                check(D.deleteDocument(resolver,uri));null
            }
            "rename" -> {
                val from=call.argument<String>("from")!!;val to=call.argument<String>("to")!!
                val old=segments(from);val next=segments(to);check(old.isNotEmpty()&&next.isNotEmpty())
                check(old.dropLast(1)==next.dropLast(1)){"Rename within the same folder only"}
                check(resolve(tree,to)==null)
                check(D.renameDocument(resolver,resolve(tree,from)?:error("Not found"),next.last())!=null);null
            }
            else -> error("Unknown storage operation")
        }
    }
}
