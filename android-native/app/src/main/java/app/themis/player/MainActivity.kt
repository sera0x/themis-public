package app.themis.player

import android.content.ComponentName
import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.session.MediaController
import androidx.media3.session.SessionToken
import coil.compose.AsyncImage
import com.google.common.util.concurrent.MoreExecutors
import kotlinx.coroutines.*
import okhttp3.*
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONArray
import org.json.JSONObject
import java.io.File

const val BASE = "https://themis.dkit.name.ng"

data class Track(val id: String, val title: String, val artist: String, val art: String?)

class Api(private val cookieFile: File) {
    private val client = OkHttpClient()
    private var cookie: String? = if (cookieFile.exists()) cookieFile.readText().ifBlank { null } else null
    val loggedIn get() = cookie != null

    private fun req(path: String): Request.Builder {
        val b = Request.Builder().url(BASE + path)
        cookie?.let { b.header("Cookie", it) }
        return b
    }

    suspend fun login(email: String, password: String): String = withContext(Dispatchers.IO) {
        val body = JSONObject().put("email", email).put("password", password).toString()
            .toRequestBody("application/json".toMediaType())
        client.newCall(req("/auth/password").post(body).build()).execute().use { r ->
            val text = r.body?.string() ?: ""
            val setCookie = r.headers("Set-Cookie").firstOrNull { it.startsWith("themis_session") }
            if (setCookie != null) {
                cookie = setCookie.substringBefore(";")
                cookieFile.writeText(cookie!!)
                "ok"
            } else if (text.contains("needs_code")) "needs_code"
            else "error:${r.code}"
        }
    }

    suspend fun getJson(path: String): JSONObject? = withContext(Dispatchers.IO) {
        runCatching {
            client.newCall(req(path).build()).execute().use { r ->
                if (!r.isSuccessful) null else JSONObject(r.body?.string() ?: "{}")
            }
        }.getOrNull()
    }

    fun audioUrl(trackId: String) = "$BASE/audio/$trackId"
    fun cookieHeader() = cookie
}

fun parseTracks(json: JSONObject?): List<Track> {
    if (json == null) return emptyList()
    val out = mutableListOf<Track>()
    fun walk(v: Any?) {
        when (v) {
            is JSONObject -> {
                val id = v.optString("id"); val title = v.optString("title")
                if (id.isNotBlank() && title.isNotBlank()) {
                    out += Track(id, title, v.optString("artist_name", v.optString("artist")),
                        v.optString("artwork_url", v.optString("image_url")).ifBlank { null })
                }
                v.keys().forEach { walk(v.opt(it)) }
            }
            is JSONArray -> for (i in 0 until v.length()) walk(v.opt(i))
        }
    }
    walk(json)
    return out.distinctBy { it.id }.take(60)
}

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val api = Api(File(filesDir, "cookie.txt"))
        setContent { ThemisApp(api) }
    }
}

@Composable
fun ThemisApp(api: Api) {
    val ctx = LocalContext.current
    val scheme = if (Build.VERSION.SDK_INT >= 31) dynamicDarkColorScheme(ctx)
        else darkColorScheme(background = Color.Black, surface = Color(0xFF0B0B0C),
            primary = Color.White, onBackground = Color.White, onSurface = Color.White)
    MaterialTheme(colorScheme = scheme.copy(background = Color.Black, surface = Color(0xFF0B0B0C))) {
        var loggedIn by remember { mutableStateOf(api.loggedIn) }
        if (!loggedIn) LoginScreen(api) { loggedIn = true }
        else MainScreen(api)
    }
}

@Composable
fun LoginScreen(api: Api, onDone: () -> Unit) {
    var email by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var status by remember { mutableStateOf("") }
    val scope = rememberCoroutineScope()
    Column(Modifier.fillMaxSize().background(Color.Black).padding(28.dp),
        verticalArrangement = Arrangement.Center) {
        Text("THEMIS", color = Color.White, fontSize = 44.sp, fontWeight = FontWeight.Black)
        Text("Your music. Your flow.", color = Color.Gray, fontSize = 16.sp)
        Spacer(Modifier.height(36.dp))
        OutlinedTextField(email, { email = it }, label = { Text("Email") },
            modifier = Modifier.fillMaxWidth(), singleLine = true)
        Spacer(Modifier.height(12.dp))
        OutlinedTextField(password, { password = it }, label = { Text("Password") },
            modifier = Modifier.fillMaxWidth(), singleLine = true,
            visualTransformation = PasswordVisualTransformation())
        Spacer(Modifier.height(20.dp))
        Button(onClick = {
            scope.launch {
                status = "Signing in…"
                when (val r = api.login(email.trim(), password)) {
                    "ok" -> onDone()
                    "needs_code" -> status = "Check your email for the code, then sign in on the web once."
                    else -> status = "Sign-in failed ($r)"
                }
            }
        }, modifier = Modifier.fillMaxWidth().height(54.dp)) { Text("Sign in") }
        if (status.isNotBlank()) {
            Spacer(Modifier.height(14.dp)); Text(status, color = Color.Gray)
        }
    }
}

@Composable
fun MainScreen(api: Api) {
    val ctx = LocalContext.current
    var tab by remember { mutableIntStateOf(0) }
    var tracks by remember { mutableStateOf<List<Track>>(emptyList()) }
    var query by remember { mutableStateOf("") }
    var current by remember { mutableStateOf<Track?>(null) }
    var playing by remember { mutableStateOf(false) }
    var controller by remember { mutableStateOf<MediaController?>(null) }
    val scope = rememberCoroutineScope()

    LaunchedEffect(Unit) {
        val token = SessionToken(ctx, ComponentName(ctx, PlaybackService::class.java))
        val future = MediaController.Builder(ctx, token).buildAsync()
        future.addListener({ controller = future.get() }, MoreExecutors.directExecutor())
        tracks = parseTracks(api.getJson("/home"))
        if (tracks.isEmpty()) tracks = parseTracks(api.getJson("/explore/artists?limit=30"))
    }

    fun play(t: Track) {
        current = t; playing = true
        val item = MediaItem.Builder()
            .setUri(api.audioUrl(t.id))
            .setMediaMetadata(MediaMetadata.Builder().setTitle(t.title).setArtist(t.artist).build())
            .build()
        controller?.apply { setMediaItem(item); prepare(); play() }
    }

    Scaffold(
        containerColor = Color.Black,
        bottomBar = {
            Column {
                current?.let { t ->
                    Row(Modifier.fillMaxWidth().background(Color(0xFF141416)).padding(12.dp),
                        verticalAlignment = Alignment.CenterVertically) {
                        AsyncImage(t.art, null, Modifier.size(48.dp).clip(RoundedCornerShape(8.dp)))
                        Spacer(Modifier.width(12.dp))
                        Column(Modifier.weight(1f)) {
                            Text(t.title, color = Color.White, maxLines = 1)
                            Text(t.artist, color = Color.Gray, maxLines = 1, fontSize = 13.sp)
                        }
                        IconButton(onClick = {
                            if (playing) controller?.pause() else controller?.play()
                            playing = !playing
                        }) {
                            Icon(if (playing) Icons.Filled.Pause else Icons.Filled.PlayArrow,
                                null, tint = Color.White)
                        }
                    }
                }
                NavigationBar(containerColor = Color.Black) {
                    listOf("Home" to Icons.Filled.Home, "Search" to Icons.Filled.Search,
                        "Library" to Icons.Filled.LibraryMusic).forEachIndexed { i, (label, icon) ->
                        NavigationBarItem(selected = tab == i, onClick = { tab = i },
                            icon = { Icon(icon, label) }, label = { Text(label) })
                    }
                }
            }
        }
    ) { pad ->
        Column(Modifier.fillMaxSize().padding(pad).padding(horizontal = 20.dp)) {
            Spacer(Modifier.height(18.dp))
            Text(when (tab) { 0 -> "Home"; 1 -> "Search"; else -> "Library" },
                color = Color.White, fontSize = 34.sp, fontWeight = FontWeight.Black)
            if (tab == 1) {
                Spacer(Modifier.height(12.dp))
                OutlinedTextField(query, { query = it }, label = { Text("Search songs") },
                    modifier = Modifier.fillMaxWidth(), singleLine = true,
                    trailingIcon = {
                        IconButton(onClick = {
                            scope.launch {
                                tracks = parseTracks(api.getJson(
                                    "/search?q=" + java.net.URLEncoder.encode(query, "UTF-8")))
                            }
                        }) { Icon(Icons.Filled.Search, "Go") }
                    })
            }
            Spacer(Modifier.height(14.dp))
            if (tracks.isEmpty()) {
                Text("Loading your music…", color = Color.Gray)
            } else {
                LazyColumn {
                    items(tracks) { t ->
                        Row(Modifier.fillMaxWidth().clickable { play(t) }.padding(vertical = 9.dp),
                            verticalAlignment = Alignment.CenterVertically) {
                            AsyncImage(t.art, null,
                                Modifier.size(54.dp).clip(RoundedCornerShape(10.dp))
                                    .background(Color(0xFF1C1C1E)))
                            Spacer(Modifier.width(14.dp))
                            Column(Modifier.weight(1f)) {
                                Text(t.title, color = Color.White, maxLines = 1,
                                    fontWeight = FontWeight.SemiBold)
                                Text(t.artist, color = Color.Gray, maxLines = 1, fontSize = 13.sp)
                            }
                            Icon(Icons.Filled.PlayArrow, null, tint = Color.Gray)
                        }
                    }
                }
            }
        }
    }
}
