module OscaRCBLS

using JavaCall
import MathOptInterface as MOI
import MathOptVRP

const deps_file = joinpath(@__DIR__, "..", "deps", "deps.jl")
isfile(deps_file) || error(
    "OscaRCBLS is not built. Run `Pkg.build(\"OscaRCBLS\")` or `] build OscaRCBLS`.",
)
include(deps_file)

"""
    oscar_java_init(init_java::Bool=true)

Add OscaR CBLS and its Scala runtime to JavaCall's classpath. Call with
`false` before `JavaCall.init()` when sharing the JVM with another package.
"""
function oscar_java_init(init_java::Bool=true)
    foreach(JavaCall.addClassPath, oscar_cbls_jars)
    if init_java
        JavaCall.addOpts("-Xss2m")
        JavaCall.init()
    end
    return
end

function __init__()
    get(ENV, "JULIA_REGISTRYCI_AUTOMERGE", "") == "true" || oscar_java_init()
end

const JModel = @jimport oscar.cbls.modeling.Model
const JStore = @jimport oscar.cbls.core.computation.Store
const JIntVariable = @jimport oscar.cbls.core.computation.integer.IntVariable
const JObjective = @jimport oscar.cbls.core.computation.objective.Objective
const JVRS = @jimport oscar.cbls.modeling.routing.VRS
const JOscaRHelper = @jimport OscaRHelper

"A thin Julia owner for an OscaR CBLS model."
struct Model
    java::JModel
end

"An integer decision or derived variable managed by an OscaR model."
struct IntVariable
    java::JIntVariable
end

Model(name::AbstractString="<unnamed model>"; debug_level::Integer=0) =
    Model(JModel((JString, jint), String(name), Int32(debug_level)))

function intvar(
    model::Model,
    initial::Integer,
    lower::Integer,
    upper::Integer;
    name::AbstractString="",
)
    variable = jcall(
        model.java,
        "intVar",
        JIntVariable,
        (jlong, jlong, jlong, JString),
        Int64(initial),
        Int64(lower),
        Int64(upper),
        String(name),
    )
    return IntVariable(variable)
end

function binaryvar(model::Model, initial::Integer=0; name::AbstractString="")
    variable = jcall(
        model.java,
        "binaryVar",
        JIntVariable,
        (jlong, JString),
        Int64(initial),
        String(name),
    )
    return IntVariable(variable)
end

function Base.close(model::Model)
    jcall(model.java, "close", Nothing, ())
    return model
end

function Base.isopen(model::Model)
    store = jcall(model.java, "store", JStore, ())
    return iszero(jcall(store, "isClosed", jboolean, ()))
end
value(variable::IntVariable) = Int(jcall(variable.java, "value", jlong, ()))
pending_value(variable::IntVariable) = Int(jcall(variable.java, "pendingValue", jlong, ()))

function assign!(variable::IntVariable, new_value::Integer)
    jcall(variable.java, raw"$colon$eq", Nothing, (jlong,), Int64(new_value))
    return variable
end

function _binary_variable_method(method::String, left::IntVariable, right::IntVariable)
    return IntVariable(jcall(left.java, method, JIntVariable, (JIntVariable,), right.java))
end

Base.:+(left::IntVariable, right::IntVariable) =
    _binary_variable_method(raw"$plus", left, right)
Base.:-(left::IntVariable, right::IntVariable) =
    _binary_variable_method(raw"$minus", left, right)
Base.:*(left::IntVariable, right::IntVariable) =
    _binary_variable_method(raw"$times", left, right)

export Model, IntVariable, intvar, binaryvar, assign!, value, pending_value
export oscar_java_init, JModel, JStore, JIntVariable, JObjective

include("MOI_wrapper.jl")
export Optimizer

end
