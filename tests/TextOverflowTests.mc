import Toybox.Test;
import Toybox.Lang;

(:test)
function overflowScrollStaysWithinEndpoints(logger as Test.Logger) as Boolean {
    var distance = 48;
    var cycle = TextOverflow.scrollCycleMs(distance);
    Test.assertEqual(TextOverflow.scrollOffset(0, distance), 0);
    Test.assertEqual(TextOverflow.scrollOffset(1999, distance), 0);
    Test.assertEqual(TextOverflow.scrollOffset(2000, distance), 0);
    Test.assert(TextOverflow.scrollOffset(4000, distance) > 0);
    Test.assertEqual(TextOverflow.scrollOffset(6000, distance), distance);
    Test.assertEqual(TextOverflow.scrollOffset(8000, distance), distance);
    Test.assertEqual(TextOverflow.scrollOffset(cycle, distance), 0);
    Test.assertEqual(TextOverflow.scrollOffset(1000, 0), 0);
    return true;
}

(:test)
function everyRowHasAFixedVerticalSlot(logger as Test.Logger) as Boolean {
    var rowHeight = 36;
    var firstRowTop = 42;
    Test.assertEqual(TextOverflow.rowTop(0, firstRowTop, rowHeight), 42);
    Test.assertEqual(TextOverflow.rowTop(4, firstRowTop, rowHeight), 186);
    Test.assertEqual(TextOverflow.rowCapacity(364, 32), 10);
    Test.assertEqual(TextOverflow.rowCapacity(120, 32), 3);
    return true;
}
