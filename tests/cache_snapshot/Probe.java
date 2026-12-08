// Exercise the same iq80 implementation that Nextflow uses to recover its task cache.
import java.io.File;
import java.nio.ByteBuffer;
import java.util.Arrays;
import java.util.HashSet;
import java.util.Set;
import org.iq80.leveldb.CompressionType;
import org.iq80.leveldb.DB;
import org.iq80.leveldb.Options;
import org.iq80.leveldb.WriteBatch;
import static org.iq80.leveldb.impl.Iq80DBFactory.factory;

public class Probe {
    // Each batch touches this key so sorted-table key ranges overlap and compact.
    static final byte[] COUNT = {(byte) 0xff};
    static byte[] key(int i) { return ByteBuffer.allocate(4).putInt(i).array(); }

    static void write(DB db, File path, int seconds) throws Exception {
        long until = System.nanoTime() + seconds * 1_000_000_000L;
        Set<String> previousTables = new HashSet<>();
        boolean compacted = false;
        int count = 0;
        while (System.nanoTime() < until) {
            for (int batch = 0; batch < 250; batch++) {
                byte[] value = new byte[512];
                ByteBuffer.wrap(value).putInt(count);
                try (WriteBatch writes = db.createWriteBatch()) {
                    writes.put(key(count++), value);
                    writes.put(COUNT, key(count));
                    db.write(writes);
                }
            }
            Set<String> tables = new HashSet<>(Arrays.asList(path.list((dir, name) ->
                name.endsWith(".sst") || name.endsWith(".ldb"))));
            if (!tables.containsAll(previousTables)) compacted = true;
            previousTables = tables;
            Thread.sleep(150);
        }
        if (!compacted) throw new IllegalStateException("No table replacement observed");
        System.out.println("Observed compaction while writing " + count + " records");
    }

    static void verify(DB db) {
        int count = ByteBuffer.wrap(db.get(COUNT)).getInt();
        if (count == 0) throw new IllegalStateException("Empty database");
        for (int i = 0; i < count; i++) {
            byte[] expected = new byte[512];
            ByteBuffer.wrap(expected).putInt(i);
            if (!Arrays.equals(db.get(key(i)), expected))
                throw new IllegalStateException("Missing or incorrect record " + i);
        }
        System.out.println(count);
    }

    public static void main(String[] args) throws Exception {
        boolean writer = args[0].equals("write");
        File path = new File(args[1]);
        Options options = new Options().createIfMissing(writer).compressionType(CompressionType.NONE)
            .writeBufferSize(64 * 1024).paranoidChecks(true);
        try (DB db = factory.open(path, options)) {
            if (writer) write(db, path, Integer.parseInt(args[2]));
            else verify(db);
        }
    }
}
