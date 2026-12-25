pluginManagement { repositories { google(); mavenCentral(); gradlePluginPortal() } }
dependencyResolutionManagement { repositories { google(); mavenCentral() } }
rootProject.name = "THEMIS"
include(":app")

// TEMP diagnostic (bundle181): surface the real build failure as
// ::error:: annotations; remove once proof is green.
gradle.buildFinished {
    var t: Throwable? = failure
    var depth = 0
    while (t != null && depth < 6) {
        println("::error::CI-FAIL[$depth] " +
            t.javaClass.name + ": " +
            (t.message ?: "").replace("\n", " | ").take(900))
        t = t.cause
        depth++
    }
}
