using Test
using OscaRCBLS

@testset "OscaRCBLS model and propagation" begin
    model = Model("smoke test")
    x = intvar(model, 2, 0, 10; name="x")
    y = binaryvar(model, 1; name="y")
    z = x + y

    @test isopen(model)
    close(model)
    @test !isopen(model)
    @test value(z) == 3

    assign!(x, 7)
    @test pending_value(x) == 7
    @test value(z) == 8
end

using MathOptVRP
MathOptVRP.Tests.runtests(OscaRCBLS.Optimizer; time_limit=5)
