/// Pure planning rules, no data access
Class MondayRush.PlanRules
{

// needs to be unexpired at asOf and still have minDays left on the need date
// (exactly minDays is fine)
/// pBoundary empty = the saved setting: with tooSoon a lot that expires on day need + minDays is out as well
ClassMethod IsEligible(pExpires As %String, pNeedDay As %Integer, pMinDays As %Integer, pAsOfDay As %Integer, pBoundary As %String = "") As %Boolean
{
    if pExpires = "" return 0
    return '..IsBefore(pExpires, pAsOfDay) && '..IsBefore(pExpires, pNeedDay + pMinDays + ##class(MondayRush.Config).EdgeDays(pBoundary))
}

ClassMethod IsBefore(pTimestamp As %String, pDay As %Integer) As %Boolean
{
    // fixed width timestamps sort like the moments they stand for; "a ] b" means a sorts after b
    return ($zdate(pDay, 3)_" 00:00:00") ] pTimestamp
}

ClassMethod DayOf(pTimestamp As %String) As %Integer
{
    return $zdateh($extract(pTimestamp, 1, 10), 3)
}

// delivered is already in stock. unshipped never goes below zero,
// even for over-shipped lines
ClassMethod SplitLine(pOrdered As %Numeric, pShipments As %DynamicArray) As %DynamicObject
{
    set delivered = 0, moving = 0, pieces = []
    set iterator = pShipments.%GetIterator()
    while iterator.%GetNext(.key, .shipment) {
        if shipment.actual '= "" {
            set delivered = delivered + shipment.quantity
        } elseif shipment.quantity > 0 {
            set moving = moving + shipment.quantity
            do pieces.%Push(shipment)
        }
    }
    set unshipped = pOrdered - delivered - moving
    if unshipped < 0 set unshipped = 0
    set split = {}
    do split.%Set("delivered", delivered, "number")
    do split.%Set("inTransit", moving, "number")
    do split.%Set("unshipped", unshipped, "number")
    do split.%Set("pieces", pieces)
    return split
}

// late share x avg days late = total days late / deliveries, nearest day
ClassMethod ExpectedDelayDays(pDaysLateTotal As %Integer, pDelivered As %Integer) As %Integer
{
    if pDelivered = 0 return 0
    return ((pDaysLateTotal / pDelivered) + 0.5) \ 1
}

// 7 day pieces, qty by days, largest remainder (earlier wins ties). sums exactly
ClassMethod Tranches(pStartDay As %Integer, pPeriodDays As %Integer, pQuantity As %Integer) As %DynamicArray
{
    set period = $select(pPeriodDays < 1: 1, 1: pPeriodDays)
    set count = (period + 6) \ 7, given = 0
    for i = 1:1:count {
        set length = $select(i < count: 7, 1: period - (7 * (count - 1)))
        // whole numbers throughout, so no rounding error can creep in
        set share(i) = (pQuantity * length) \ period, length(i) = length
        set order(-((pQuantity * length) # period), i) = ""
        set given = given + share(i)
    }
    set rest = "", left = pQuantity - given
    for {
        quit:left'>0
        set rest = $order(order(rest))
        quit:rest=""
        set i = ""
        for {
            set i = $order(order(rest, i))
            quit:((i="")||(left'>0))
            set share(i) = share(i) + 1, left = left - 1
        }
    }
    set list = []
    for i = 1:1:count {
        set start = pStartDay + (7 * (i - 1))
        set tranche = {}
        do tranche.%Set("number", i, "number")
        do tranche.%Set("startDay", start, "number")
        do tranche.%Set("endDay", start + length(i) - 1, "number")
        do tranche.%Set("quantity", share(i), "number")
        do list.%Push(tranche)
    }
    return list
}

// past = ended pieces plus the gone days of the running one (split by days).
// includePast takes whole pieces on their own start dates instead
ClassMethod Schedule(pRows As %DynamicArray, pAsOfDay As %Integer, pSpread As %String, pIncludePast As %Boolean) As %DynamicObject
{
    set live = [], elapsed = []
    set iterator = pRows.%GetIterator()
    while iterator.%GetNext(.key, .row) {
        set start = $zdateh(row.startDate, 3)
        set period = $select(row.periodDays < 1: 1, 1: row.periodDays)
        set tranches = ..Tranches(start, $select(pSpread = "none": 1, 1: period), row.quantity)
        if pSpread = "none" do tranches.%Get(0).%Set("endDay", start + period - 1, "number")

        set pieces = tranches.%GetIterator()
        while pieces.%GetNext(.index, .tranche) {
            set from = tranche.startDay, to = tranche.endDay, quantity = tranche.quantity
            if pIncludePast do live.%Push(..Piece(row, tranche.number, from, to, quantity, from))
            if to < pAsOfDay {
                do elapsed.%Push(..Piece(row, tranche.number, from, to, quantity, from, pIncludePast))
            } elseif from < pAsOfDay {
                do ..SplitByDays(quantity, pAsOfDay - from, to - pAsOfDay + 1, .gone, .left)
                do elapsed.%Push(..Piece(row, tranche.number, from, pAsOfDay - 1, gone, from, pIncludePast))
                if 'pIncludePast do live.%Push(..Piece(row, tranche.number, pAsOfDay, to, left, pAsOfDay))
            } elseif 'pIncludePast {
                do live.%Push(..Piece(row, tranche.number, from, to, quantity, from))
            }
        }
    }
    return {"live": (live), "elapsed": (elapsed)}
}

// at most one spare basket; days gone win a tie
ClassMethod SplitByDays(pQuantity As %Integer, pGoneDays As %Integer, pLeftDays As %Integer, Output pGone As %Integer, Output pLeft As %Integer)
{
    set days = pGoneDays + pLeftDays
    set pGone = (pQuantity * pGoneDays) \ days, pLeft = (pQuantity * pLeftDays) \ days
    if (pGone + pLeft) < pQuantity {
        if ((pQuantity * pLeftDays) # days) > ((pQuantity * pGoneDays) # days) {
            set pLeft = pLeft + 1
        } else {
            set pGone = pGone + 1
        }
    }
}

ClassMethod Piece(pRow As %DynamicObject, pNumber As %Integer, pFrom As %Integer, pTo As %Integer, pQuantity As %Integer, pNeedDay As %Integer, pIncluded = "") As %DynamicObject [ Private ]
{
    set item = {"id": (pRow.id), "product": (pRow.product)}
    do item.%Set("tranche", pNumber, "number")
    do item.%Set("trancheStart", $zdate(pFrom, 3))
    do item.%Set("trancheEnd", $zdate(pTo, 3))
    do item.%Set("quantity", pQuantity, "number")
    do item.%Set("needDate", $zdate(pNeedDay, 3))
    // only elapsed entries say whether the plan took them
    if pIncluded '= "" do item.%Set("includedInPlan", ''pIncluded, "boolean")
    return item
}

// due = ETA, or requested date if not shipped. riskAdjusted adds the delay.
// past dates become asOf+1 and get flagged
ClassMethod ArrivalDay(pDueDay As %Integer, pDelayDays As %Integer, pMode As %String, pAsOfDay As %Integer, Output pOverdue As %Boolean) As %Integer
{
    set pOverdue = (pDueDay < pAsOfDay)
    set promised = $select(pOverdue: pAsOfDay + 1, 1: pDueDay)
    if pMode '= "riskAdjusted" return promised

    set delayed = pDueDay + pDelayDays
    set pOverdue = (delayed < pAsOfDay)
    if pOverdue set delayed = pAsOfDay + 1
    // a delay must never make goods arrive earlier than promised mode
    if delayed < promised {
        set delayed = promised, pOverdue = 1
    }
    return delayed
}

ClassMethod PackByDay(pExpires As %String, pMinDays As %Integer) As %Integer
{
    return ..DayOf(pExpires) - pMinDays - ##class(MondayRush.Config).EdgeDays()
}

// money band 10000/5000/1000/250 gives 1-4, else 5. within 7 days one step up, past 28 one down.
// $0 stays 5. write-offs stop at 2 so they cannot bury shortages
ClassMethod Severity(pMoney As %Numeric, pDays As %Integer, pType As %String = "") As %Integer
{
    if pMoney <= 0 return 5
    set band = $select(pMoney >= 10000: 1, pMoney >= 5000: 2, pMoney >= 1000: 3, pMoney >= 250: 4, 1: 5)
    if pDays <= 7 set band = band - 1
    if pDays > 28 set band = band + 1
    set highest = $select(pType = "WRITE_OFF_OR_SELL": 2, 1: 1)
    return $select(band < highest: highest, band > 5: 5, 1: band)
}

}
