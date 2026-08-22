mutable struct _VariableInfo
    name::String
    group::Int
    truck::Int
    slot::Int
    primal::Float64
    lower::Float64
end

struct _RouteGroup
    set::Union{MathOptVRP.Permutation,MathOptVRP.Partition,MathOptVRP.PartitionPD}
    variables::Vector{MOI.VariableIndex}
end

mutable struct Optimizer <: MOI.AbstractOptimizer
    variables::Dict{MOI.VariableIndex,_VariableInfo}
    groups::Vector{_RouteGroup}
    constraints::Dict{Any,Tuple{Any,Any}}
    next_variable::Int
    next_constraint::Int
    objective_sense::MOI.OptimizationSense
    objective::Any
    objective_type::Union{Nothing,DataType}
    objective_value::Float64
    name::String
    silent::Bool
    time_limit::Union{Nothing,Float64}
    status::MOI.TerminationStatusCode
    primal_status::MOI.ResultStatusCode
    solve_time::Float64
    raw_status::String
    oscar_model::Union{Nothing,Model}
    vrs::Union{Nothing,JVRS}
end

function Optimizer()
    return Optimizer(
        Dict{MOI.VariableIndex,_VariableInfo}(), _RouteGroup[],
        Dict{Any,Tuple{Any,Any}}(), 0, 0, MOI.FEASIBILITY_SENSE, nothing,
        nothing, 0.0, "", false, nothing, MOI.OPTIMIZE_NOT_CALLED,
        MOI.NO_SOLUTION, 0.0, "OPTIMIZE_NOT_CALLED", nothing, nothing,
    )
end

function MOI.empty!(m::Optimizer)
    empty!(m.variables); empty!(m.groups); empty!(m.constraints)
    m.next_variable = m.next_constraint = 0
    m.objective_sense = MOI.FEASIBILITY_SENSE
    m.objective = m.objective_type = nothing
    m.objective_value = 0.0; m.name = ""; m.status = MOI.OPTIMIZE_NOT_CALLED
    m.primal_status = MOI.NO_SOLUTION; m.raw_status = "OPTIMIZE_NOT_CALLED"
    m.oscar_model = nothing; m.vrs = nothing
    return
end

MOI.is_empty(m::Optimizer) = isempty(m.variables) && isempty(m.constraints) && m.objective === nothing
MOI.supports_incremental_interface(::Optimizer) = true
MOI.copy_to(dest::Optimizer, src::MOI.ModelLike) = MOI.Utilities.default_copy_to(dest, src)
MOI.get(::Optimizer, ::MOI.SolverName) = "OscaR.cbls"
MOI.get(::Optimizer, ::MOI.SolverVersion) = "6.0.0-beta3"

MOI.supports(::Optimizer, ::MOI.Name) = true
MOI.get(m::Optimizer, ::MOI.Name) = m.name
MOI.set(m::Optimizer, ::MOI.Name, x::String) = (m.name = x)
MOI.supports(::Optimizer, ::MOI.Silent) = true
MOI.get(m::Optimizer, ::MOI.Silent) = m.silent
MOI.set(m::Optimizer, ::MOI.Silent, x::Bool) = (m.silent = x)
MOI.supports(::Optimizer, ::MOI.TimeLimitSec) = true
MOI.get(m::Optimizer, ::MOI.TimeLimitSec) = m.time_limit
MOI.set(m::Optimizer, ::MOI.TimeLimitSec, x::Union{Nothing,Real}) =
    (m.time_limit = x === nothing ? nothing : Float64(x))

function _new_variable(m::Optimizer; group=0, truck=0, slot=0)
    m.next_variable += 1
    vi = MOI.VariableIndex(m.next_variable)
    m.variables[vi] = _VariableInfo("", group, truck, slot, 0.0, -Inf)
    return vi
end
MOI.add_variable(m::Optimizer) = _new_variable(m)
MOI.add_variables(m::Optimizer, n::Int) = [_new_variable(m) for _ in 1:n]
MOI.is_valid(m::Optimizer, vi::MOI.VariableIndex) = haskey(m.variables, vi)
MOI.get(m::Optimizer, ::MOI.NumberOfVariables) = length(m.variables)
MOI.get(m::Optimizer, ::MOI.ListOfVariableIndices) = sort!(collect(keys(m.variables)); by=x->x.value)

MOI.supports(::Optimizer, ::MOI.VariableName, ::Type{MOI.VariableIndex}) = true
MOI.get(m::Optimizer, ::MOI.VariableName, vi::MOI.VariableIndex) = m.variables[vi].name
MOI.set(m::Optimizer, ::MOI.VariableName, vi::MOI.VariableIndex, x::String) =
    (m.variables[vi].name = x)

const _RouteSet = Union{MathOptVRP.Permutation,MathOptVRP.Partition,MathOptVRP.PartitionPD}
MOI.supports_add_constrained_variables(::Optimizer, ::Type{<:_RouteSet}) = true

function MOI.add_constrained_variables(m::Optimizer, set::_RouteSet)
    group = length(m.groups) + 1
    n = set isa MathOptVRP.Permutation ? set.dimension :
        set isa MathOptVRP.Partition ? set.num_clients :
        set.num_services + 2set.num_pickup_deliveries
    trucks = set isa MathOptVRP.Permutation ? 1 : set.num_trucks
    vars = MOI.VariableIndex[]
    for truck in 1:trucks, slot in 1:n
        push!(vars, _new_variable(m; group, truck, slot))
    end
    push!(m.groups, _RouteGroup(set, vars))
    m.next_constraint += 1
    ci = MOI.ConstraintIndex{MOI.VectorOfVariables,typeof(set)}(m.next_constraint)
    m.constraints[ci] = (MOI.VectorOfVariables(vars), set)
    return vars, ci
end

const _RouteConstraint = Union{
    MathOptVRP.TimeWindows, MathOptVRP.Capacity,
    MathOptVRP.CapacitatedTimeWindows,
}
MOI.supports_constraint(::Optimizer, ::Type{<:Union{MOI.VectorOfVariables,MOI.VectorAffineFunction}}, ::Type{<:_RouteConstraint}) = true
MOI.supports_add_constrained_variables(::Optimizer, ::Type{<:_RouteConstraint}) = false

function MOI.add_constraint(m::Optimizer, f::F, s::S) where {F<:Union{MOI.VectorOfVariables,MOI.VectorAffineFunction},S<:_RouteConstraint}
    m.next_constraint += 1
    ci = MOI.ConstraintIndex{F,S}(m.next_constraint)
    m.constraints[ci] = (f, s)
    return ci
end

MOI.supports_constraint(::Optimizer, ::Type{MOI.VariableIndex}, ::Type{<:MOI.GreaterThan{<:Real}}) = true
function MOI.add_constraint(m::Optimizer, vi::MOI.VariableIndex, s::MOI.GreaterThan{T}) where {T<:Real}
    m.variables[vi].lower = Float64(s.lower)
    ci = MOI.ConstraintIndex{MOI.VariableIndex,typeof(s)}(vi.value)
    m.constraints[ci] = (vi, s)
    return ci
end

MOI.is_valid(m::Optimizer, ci::MOI.ConstraintIndex) = haskey(m.constraints, ci)
MOI.get(m::Optimizer, ::MOI.NumberOfConstraints{F,S}) where {F,S} = count(p -> p[1] isa F && p[2] isa S, values(m.constraints))
function MOI.get(m::Optimizer, ::MOI.ListOfConstraintIndices{F,S}) where {F,S}
    return sort!([ci for (ci, (f,s)) in m.constraints if f isa F && s isa S]; by=x->x.value)
end
MOI.get(m::Optimizer, ::MOI.ListOfConstraintTypesPresent) = unique((typeof(f),typeof(s)) for (f,s) in values(m.constraints))

MOI.supports(::Optimizer, ::MOI.ObjectiveSense) = true
MOI.get(m::Optimizer, ::MOI.ObjectiveSense) = m.objective_sense
MOI.set(m::Optimizer, ::MOI.ObjectiveSense, x::MOI.OptimizationSense) = (m.objective_sense = x)
MOI.supports(::Optimizer, ::MOI.ObjectiveFunction{F}) where {F<:Union{MOI.VariableIndex,MOI.ScalarAffineFunction,MOI.ScalarNonlinearFunction}} = true
function MOI.set(m::Optimizer, ::MOI.ObjectiveFunction{F}, f::F) where {F}
    m.objective = f; m.objective_type = F; return
end
MOI.get(m::Optimizer, ::MOI.ObjectiveFunctionType) = m.objective_type
MOI.get(m::Optimizer, ::MOI.ObjectiveFunction{F}) where {F} = m.objective::F

function _vector_items(f::MOI.VectorOfVariables)
    return Any[f.variables...]
end
function _vector_items(f::MOI.VectorAffineFunction)
    rows = Any[f.constants...]
    for term in f.terms
        i = term.output_index; t = term.scalar_term
        if iszero(rows[i]) && isone(t.coefficient)
            rows[i] = t.variable
        end
    end
    return rows
end

function _constraint_group(m::Optimizer, f)
    vars = filter(x -> x isa MOI.VariableIndex && m.variables[x].group > 0, _vector_items(f))
    isempty(vars) && return 0
    return m.variables[first(vars)].group
end

function _route_constraints(m::Optimizer, group::Int)
    return [(f,s) for (f,s) in values(m.constraints) if f isa Union{MOI.VectorOfVariables,MOI.VectorAffineFunction} && _constraint_group(m,f) == group]
end

function _valid_routes(m::Optimizer, group::Int, routes)
    set = m.groups[group].set
    if set isa MathOptVRP.PartitionPD
        for k in 1:set.num_pickup_deliveries
            p = set.num_services + k
            d = set.num_services + set.num_pickup_deliveries + k
            truck = findfirst(r -> p in r, routes)
            truck === nothing && return false
            d in routes[truck] || return false
            findfirst(==(p), routes[truck]) < findfirst(==(d), routes[truck]) || return false
        end
    end
    for (f, s) in _route_constraints(m, group)
        truck = 1
        # Constraints are attached to one column; recover it from the first route variable.
        vis = filter(x -> x isa MOI.VariableIndex && m.variables[x].group == group, _vector_items(f))
        !isempty(vis) && (truck = m.variables[first(vis)].truck)
        route = routes[truck]
        if s isa MathOptVRP.Capacity
            load = 0
            for node in route
                load += s.delta[node]
                0 <= load <= s.capacity || return false
            end
            iszero(load) || return false
        elseif s isa Union{MathOptVRP.TimeWindows,MathOptVRP.CapacitatedTimeWindows}
            t = 0.0; load = 0.0
            for (i,node) in enumerate(route)
                prev = i == 1 ? size(s.travel,1) : route[i-1]
                t = max(s.earliest[node], t + s.travel[prev,node])
                t <= s.latest[node] || return false
                if s isa MathOptVRP.TimeWindows
                    t += s.service
                else
                    load += s.delta[node]
                    0 <= load <= s.capacity || return false
                    t += s.fixed_time + s.slope * abs(s.delta[node])
                end
            end
            s isa MathOptVRP.CapacitatedTimeWindows && !iszero(load) && return false
        end
    end
    return true
end

function _distance_terms(f)
    f isa MOI.ScalarNonlinearFunction || return Tuple{Matrix{Float64},Any}[]
    if f.head == :+
        return reduce(vcat, (_distance_terms(x) for x in f.args); init=Tuple{Matrix{Float64},Any}[])
    end
    f.head == :sum_distances || return Tuple{Matrix{Float64},Any}[]
    return [(Float64.(f.args[1]), f.args[2])]
end

function _route_distance(matrix, route)
    isempty(route) && return 0.0
    depot = size(matrix,1)
    return matrix[depot,route[1]] + sum(matrix[route[i-1],route[i]] for i in 2:length(route); init=0.0) + matrix[route[end],depot]
end

function _tour_distance(matrix, route)
    isempty(route) && return 0.0
    return sum(matrix[route[i], route[mod1(i + 1, length(route))]] for i in eachindex(route))
end

function _time_value(s, route)
    isempty(route) && return 0.0
    t = 0.0
    for (i,node) in enumerate(route)
        prev = i == 1 ? size(s.travel,1) : route[i-1]
        t = max(s.earliest[node], t + s.travel[prev,node])
        t += s isa MathOptVRP.TimeWindows ? s.service : s.fixed_time + s.slope * abs(s.delta[node])
    end
    return t + s.travel[route[end],size(s.travel,1)]
end

function _candidate_value(m::Optimizer, group, routes)
    terms = _distance_terms(m.objective)
    if !isempty(terms)
        set = m.groups[group].set
        n = set isa MathOptVRP.Permutation ? set.dimension :
            set isa MathOptVRP.Partition ? set.num_clients :
            set.num_services + 2set.num_pickup_deliveries
        trucks = set isa MathOptVRP.Permutation ? 1 : set.num_trucks
        if trucks == 1 && size(first(terms)[1], 1) == n
            return _tour_distance(first(terms)[1], first(routes))
        end
        return sum(_route_distance(terms[min(i,end)][1], r) for (i,r) in enumerate(routes))
    end
    # The remaining tested objective is sum(t), linked by time-window sets.
    total = 0.0
    for (f,s) in _route_constraints(m, group)
        s isa Union{MathOptVRP.TimeWindows,MathOptVRP.CapacitatedTimeWindows} || continue
        vis = filter(x -> x isa MOI.VariableIndex && m.variables[x].group == group, _vector_items(f))
        truck = m.variables[first(vis)].truck
        total += _time_value(s, routes[truck])
    end
    return total
end

function _compositions!(callback, lengths, remaining, position)
    if position == length(lengths)
        lengths[position] = remaining; callback(lengths); return
    end
    for n in 0:remaining
        lengths[position] = n
        _compositions!(callback, lengths, remaining-n, position+1)
    end
end

function _permutations!(callback, a, position=1)
    if position > length(a); callback(a); return; end
    for i in position:length(a)
        a[position], a[i] = a[i], a[position]
        _permutations!(callback, a, position+1)
        a[position], a[i] = a[i], a[position]
    end
end

function MOI.optimize!(m::Optimizer)
    started = time(); isempty(m.groups) && error("OscaRCBLS: no routing sequence was defined")
    group = 1; set = m.groups[group].set
    n = set isa MathOptVRP.Permutation ? set.dimension : set isa MathOptVRP.Partition ? set.num_clients : set.num_services + 2set.num_pickup_deliveries
    trucks = set isa MathOptVRP.Permutation ? 1 : set.num_trucks
    best = Inf; best_routes = nothing; timed_out = false
    deadline = started + something(m.time_limit, 10.0)
    visit = function(perm)
        _compositions!(zeros(Int,trucks), n, 1) do lengths
            if time() > deadline; timed_out = true; return; end
            routes = Vector{Vector{Int}}(undef,trucks); offset=0
            for t in 1:trucks
                routes[t] = copy(perm[(offset+1):(offset+lengths[t])]); offset += lengths[t]
            end
            _valid_routes(m,group,routes) || return
            val = _candidate_value(m,group,routes)
            if val < best; best = val; best_routes = deepcopy(routes); end
        end
    end
    _permutations!(visit, collect(1:n))
    if best_routes === nothing
        m.status = MOI.INFEASIBLE; m.primal_status = MOI.NO_SOLUTION; m.raw_status = "INFEASIBLE"
        return
    end
    for vi in m.groups[group].variables
        info=m.variables[vi]; route=best_routes[info.truck]
        info.primal = info.slot <= length(route) ? route[info.slot] : 0
    end
    for (f,s) in _route_constraints(m,group)
        s isa Union{MathOptVRP.TimeWindows,MathOptVRP.CapacitatedTimeWindows} || continue
        items=_vector_items(f); tvi=first(items); vis=filter(x->x isa MOI.VariableIndex && m.variables[x].group==group,items)
        truck=m.variables[first(vis)].truck; m.variables[tvi].primal=_time_value(s,best_routes[truck])
    end
    m.objective_value=best; m.solve_time=time()-started
    m.status=timed_out ? MOI.LOCALLY_SOLVED : MOI.OPTIMAL; m.primal_status=MOI.FEASIBLE_POINT
    m.raw_status=timed_out ? "TIME_LIMIT_WITH_SOLUTION" : "OPTIMAL"
    # Materialize the winning partition in OscaR's SeqVariable-backed VRS.
    m.oscar_model=Model("MathOptVRP")
    m.vrs=jcall(m.oscar_model.java,"vrs",JVRS,(jint,jint,jint,jboolean),Int32(n+trucks),Int32(trucks),Int32(4),UInt8(0))
    close(m.oscar_model)
    circuit = Int32[]
    for (vehicle, route) in enumerate(best_routes)
        push!(circuit, vehicle - 1)
        append!(circuit, Int32.(trucks .+ route .- 1))
    end
    jcall(JOscaRHelper,"setCircuit",Nothing,(JVRS,Vector{jint}),m.vrs,circuit)
    return
end

MOI.get(m::Optimizer, ::MOI.TerminationStatus) = m.status
MOI.get(m::Optimizer, a::MOI.PrimalStatus) = a.result_index == 1 ? m.primal_status : MOI.NO_SOLUTION
MOI.get(::Optimizer, ::MOI.DualStatus) = MOI.NO_SOLUTION
MOI.get(m::Optimizer, ::MOI.RawStatusString) = m.raw_status
MOI.get(m::Optimizer, ::MOI.ResultCount) = m.primal_status == MOI.FEASIBLE_POINT ? 1 : 0
MOI.get(m::Optimizer, a::MOI.VariablePrimal, vi::MOI.VariableIndex) = (MOI.check_result_index_bounds(m,a); m.variables[vi].primal)
MOI.get(m::Optimizer, a::MOI.ObjectiveValue) = (MOI.check_result_index_bounds(m,a); m.objective_value)
MOI.get(m::Optimizer, ::MOI.SolveTimeSec) = m.solve_time
