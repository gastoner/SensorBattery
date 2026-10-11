import Toybox.Lang;

module TextOverflow {
    const SCROLL_SPEED_PX_PER_SECOND = 12;
    const SCROLL_HOLD_MS = 2000;

    function rowCapacity(availableHeight as Number, fontHeight as Number) as Number {
        if (fontHeight <= 0 || availableHeight <= 4) { return 0; }
        return (availableHeight - 4) / (fontHeight + 4);
    }

    function rowTop(index as Number, firstRowTop as Number, rowHeight as Number) as Number {
        return firstRowTop + (index * rowHeight);
    }

    function scrollCycleMs(overflowPx as Number) as Number {
        var distance = overflowPx;
        if (distance < 0) { distance = 0; }
        return SCROLL_HOLD_MS * 2 + ((distance * 2000 + SCROLL_SPEED_PX_PER_SECOND - 1) /
            SCROLL_SPEED_PX_PER_SECOND);
    }

    function scrollOffset(elapsedMs as Number, overflowPx as Number) as Number {
        var distance = overflowPx;
        if (distance <= 0 || elapsedMs <= SCROLL_HOLD_MS) { return 0; }
        var travelMs = (distance * 1000 + SCROLL_SPEED_PX_PER_SECOND - 1) /
            SCROLL_SPEED_PX_PER_SECOND;
        var forwardEnd = SCROLL_HOLD_MS + travelMs;
        var farHoldEnd = forwardEnd + SCROLL_HOLD_MS;
        var backwardEnd = farHoldEnd + travelMs;
        var phase = elapsedMs % backwardEnd;
        if (phase <= SCROLL_HOLD_MS) { return 0; }
        if (phase < forwardEnd) {
            var offset = ((phase - SCROLL_HOLD_MS) * SCROLL_SPEED_PX_PER_SECOND) / 1000;
            return offset > distance ? distance : offset;
        }
        if (phase <= farHoldEnd) { return distance; }
        var back = distance - (((phase - farHoldEnd) * SCROLL_SPEED_PX_PER_SECOND) / 1000);
        return back < 0 ? 0 : back;
    }

}
