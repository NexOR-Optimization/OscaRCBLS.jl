import java.util.ArrayList;
import java.util.List;
import oscar.cbls.modeling.routing.VRS;
import scala.jdk.javaapi.CollectionConverters;

/** Java-friendly conversions for the Scala-only OscaR routing API. */
public final class OscaRHelper {
    private OscaRHelper() {}

    /** Install an already encoded vehicle-marker circuit. */
    public static void setCircuit(VRS vrs, int[] encodedCircuit) {
        List<Integer> circuit = new ArrayList<>();
        for (int node : encodedCircuit) {
            circuit.add(node);
        }
        @SuppressWarnings("unchecked")
        scala.collection.Iterable<Object> values =
            (scala.collection.Iterable<Object>) (Object)
                CollectionConverters.asScala(circuit).toList();
        vrs.setCircuit(values);
    }
}
