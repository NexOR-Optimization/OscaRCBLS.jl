using Downloads
using SHA

const OSCAR_VERSION = "6.0.0-beta3"
const SCALA_VERSION = "2.13.14"
const OSCAR_URL = "https://nexus.cetic.be/repository/oscar-public/oscar/oscar-cbls_2.13/$OSCAR_VERSION/oscar-cbls_2.13-$OSCAR_VERSION.jar"
const SCALA_URL = "https://repo1.maven.org/maven2/org/scala-lang/scala-library/$SCALA_VERSION/scala-library-$SCALA_VERSION.jar"

const artifacts = [
    ("oscar-cbls.jar", OSCAR_URL, "48876ac3c4d55937b26121015cbb112a070e128eea29c61949ae9edd349f0c93"),
    ("scala-library.jar", SCALA_URL, "43e0ca1583df1966eaf02f0fbddcfb3784b995dd06bfc907209347758ce4b7e3"),
]

const DEPS_FILE = joinpath(@__DIR__, "deps.jl")
isfile(DEPS_FILE) && rm(DEPS_FILE)

paths = String[]
for (filename, url, expected_sha256) in artifacts
    path = joinpath(@__DIR__, filename)
    Downloads.download(url, path; verbose=true)
    actual_sha256 = bytes2hex(SHA.sha256(read(path)))
    actual_sha256 == expected_sha256 || error(
        "SHA-256 mismatch for $filename: expected $expected_sha256, got $actual_sha256",
    )
    push!(paths, path)
end

helper_source = joinpath(@__DIR__, "OscaRHelper.java")
helper_jar = joinpath(@__DIR__, "oscar-helper.jar")
classes_dir = joinpath(@__DIR__, "classes")
mkpath(classes_dir)
classpath = join(paths, Sys.iswindows() ? ';' : ':')
javac = joinpath(get(ENV, "JAVA_HOME", ""), "bin", Sys.iswindows() ? "javac.exe" : "javac")
isfile(javac) || (javac = Sys.which("javac"))
javac === nothing && error("A Java 21 JDK (not only a JRE) is required to build OscaRCBLS")
run(`$javac -cp $classpath -d $classes_dir $helper_source`)
jar = joinpath(dirname(javac), Sys.iswindows() ? "jar.exe" : "jar")
run(`$jar --create --file $helper_jar -C $classes_dir .`)
push!(paths, helper_jar)

open(DEPS_FILE, "w") do io
    println(io, "const oscar_cbls_jars = ", repr(paths))
end
