-- =====================================================================
-- 03_views.sql : derived values computed in views to keep base tables 3NF
-- =====================================================================
USE puums;

-- Derived full premise address (replaces stored Premise.address)
CREATE OR REPLACE VIEW vw_PremiseAddress AS
SELECT  p.premiseId,
        p.ownerUserId,
        p.regionId,
        p.premiseType,
        p.houseNo,
        p.street,
        p.area,
        r.regionName,
        c.cityName,
        c.province,
        CONCAT('House ', p.houseNo, ', ', p.street, ', ', p.area) AS fullAddress
FROM Premise p
JOIN Region r ON r.regionId = p.regionId
JOIN City   c ON c.cityId   = r.cityId;

-- Derived previousReading & unitsConsumed via window function LAG()
CREATE OR REPLACE VIEW vw_MeterReadingUsage AS
SELECT  mr.readingId,
        mr.connectionId,
        mr.recordedByUserId,
        mr.readingMonth,
        mr.readingDate,
        COALESCE(
            LAG(mr.currentReading) OVER (PARTITION BY mr.connectionId ORDER BY mr.readingMonth),
            0
        ) AS previousReading,
        mr.currentReading,
        mr.currentReading - COALESCE(
            LAG(mr.currentReading) OVER (PARTITION BY mr.connectionId ORDER BY mr.readingMonth),
            0
        ) AS unitsConsumed
FROM MeterReading mr;

-- Derived bill total, paid amount, remaining balance, and payment status
CREATE OR REPLACE VIEW vw_BillBalance AS
SELECT  b.billId,
        b.connectionId,
        b.billingMonth,
        b.issueDate,
        b.dueDate,
        b.occVersion,
        COALESCE(li.totalAmount, 0)                                     AS totalAmount,
        COALESCE(pa.paidAmount, 0)                                      AS paidAmount,
        COALESCE(li.totalAmount, 0) - COALESCE(pa.paidAmount, 0)        AS balanceDue,
        CASE
            WHEN COALESCE(pa.paidAmount, 0) >= COALESCE(li.totalAmount, 0) THEN 'Paid'
            WHEN COALESCE(pa.paidAmount, 0) > 0 THEN 'Partially Paid'
            WHEN b.dueDate < CURDATE() THEN 'Overdue'
            ELSE 'Unpaid'
        END                                                             AS status
FROM Bill b
LEFT JOIN (SELECT billId, SUM(ROUND(units * unitRate, 2)) AS totalAmount
             FROM BillLineItem GROUP BY billId) li ON li.billId = b.billId
LEFT JOIN (SELECT billId, SUM(allocatedAmount) AS paidAmount
             FROM PaymentAllocation GROUP BY billId) pa ON pa.billId = b.billId;

-- Screen 3 / 4: bill grid limited to the citizen's ACTIVE connections
CREATE OR REPLACE VIEW vw_CitizenActiveBills AS
SELECT  u.userId,
        u.cnic,
        bb.billId,
        pr.utilityType  AS utility,
        pr.providerName AS provider,
        sc.consumerNo,
        bb.billingMonth,
        bb.totalAmount,
        bb.balanceDue,
        bb.dueDate,
        bb.status,
        bb.occVersion
FROM vw_BillBalance bb
JOIN ServiceConnection sc ON sc.connectionId = bb.connectionId
JOIN Premise p            ON p.premiseId     = sc.premiseId
JOIN Users u              ON u.userId        = p.ownerUserId
JOIN Provider pr          ON pr.providerId   = sc.providerId
WHERE sc.status = 'Active';

-- Screen 14: invoice breakdown (header + line items + derived meter usage)
CREATE OR REPLACE VIEW vw_BillLineItems AS
SELECT  b.billId,
        pr.providerName,
        pr.utilityType,
        sc.consumerNo,
        sc.meterNo,
        b.billingMonth,
        b.dueDate,
        bb.status,
        mru.previousReading,
        mru.currentReading,
        mru.unitsConsumed,
        li.itemNo,
        li.chargeType,
        li.chargeDescription,
        li.units,
        li.unitRate,
        ROUND(li.units * li.unitRate, 2) AS lineAmount
FROM Bill b
JOIN vw_BillBalance bb         ON bb.billId        = b.billId
JOIN ServiceConnection sc      ON sc.connectionId  = b.connectionId
JOIN Provider pr               ON pr.providerId    = sc.providerId
JOIN BillLineItem li           ON li.billId        = b.billId
LEFT JOIN vw_MeterReadingUsage mru
                               ON mru.connectionId = b.connectionId
                              AND mru.readingMonth = b.billingMonth;

-- Screen 16: settled payments + rolled-back payment attempts
CREATE OR REPLACE VIEW vw_PaymentLedger AS
SELECT  pay.paymentId,
        CONCAT('TXN-', LPAD(pay.paymentId, 5, '0'))  AS transactionRef,
        u.userId,
        u.cnic,
        pay.paymentDate,
        SUM(pa.allocatedAmount)                      AS amountPaid,
        pay.paymentMethod,
        'Successful'                                 AS transactionStatus,
        GROUP_CONCAT(CONCAT(pr.utilityType, ' ', DATE_FORMAT(b.billingMonth, '%b %Y'),
                            ' (Rs. ', pa.allocatedAmount, ')')
                     ORDER BY b.dueDate SEPARATOR '; ') AS allocatedBills
FROM Payment pay
JOIN PaymentAllocation pa ON pa.paymentId    = pay.paymentId
JOIN Bill b               ON b.billId        = pa.billId
JOIN ServiceConnection sc ON sc.connectionId = b.connectionId
JOIN Premise p            ON p.premiseId     = sc.premiseId
JOIN Users u              ON u.userId        = p.ownerUserId
JOIN Provider pr          ON pr.providerId   = sc.providerId
GROUP BY pay.paymentId, u.userId, u.cnic, pay.paymentDate, pay.paymentMethod
UNION ALL
SELECT  NULL                                         AS paymentId,
        CONCAT('FAIL-', LPAD(pal.attemptId, 5, '0')) AS transactionRef,
        u.userId,
        u.cnic,
        pal.attemptedAt                              AS paymentDate,
        pal.attemptedAmount                          AS amountPaid,
        pal.paymentMethod,
        'Failed'                                     AS transactionStatus,
        pal.errorReason                              AS allocatedBills
FROM PaymentAttemptLog pal
JOIN Users u ON u.userId = pal.userId;

-- Screen 9: unpaid / partially paid bills by provider and region
CREATE OR REPLACE VIEW vw_OutstandingDebt AS
SELECT  pr.providerName,
        r.regionName,
        COUNT(*)           AS unpaidBills,
        SUM(bb.balanceDue) AS amountOutstanding,
        MIN(bb.dueDate)    AS oldestDueDate
FROM vw_BillBalance bb
JOIN ServiceConnection sc ON sc.connectionId = bb.connectionId
JOIN Premise p            ON p.premiseId     = sc.premiseId
JOIN Region r             ON r.regionId      = p.regionId
JOIN Provider pr          ON pr.providerId   = sc.providerId
WHERE bb.balanceDue > 0
GROUP BY pr.providerName, r.regionName;

-- Screen 9: collection efficiency per billing month and provider
CREATE OR REPLACE VIEW vw_CollectionEfficiency AS
SELECT  bb.billingMonth,
        pr.providerName,
        SUM(bb.totalAmount)                                                 AS amountBilled,
        SUM(bb.paidAmount)                                                  AS amountCollected,
        ROUND(100 * SUM(bb.paidAmount) / NULLIF(SUM(bb.totalAmount), 0), 1) AS efficiencyPct
FROM vw_BillBalance bb
JOIN ServiceConnection sc ON sc.connectionId = bb.connectionId
JOIN Provider pr          ON pr.providerId   = sc.providerId
GROUP BY bb.billingMonth, pr.providerName;

-- Screen 9 heatmap: units consumed per region and utility
CREATE OR REPLACE VIEW vw_RegionalConsumption AS
SELECT  mru.readingMonth,
        r.regionName,
        SUM(CASE WHEN pr.utilityType = 'Electricity' THEN mru.unitsConsumed ELSE 0 END) AS electricityUnits,
        SUM(CASE WHEN pr.utilityType = 'Gas'         THEN mru.unitsConsumed ELSE 0 END) AS gasUnits,
        SUM(CASE WHEN pr.utilityType = 'Piped Water' THEN mru.unitsConsumed ELSE 0 END) AS waterUnits
FROM vw_MeterReadingUsage mru
JOIN ServiceConnection sc ON sc.connectionId = mru.connectionId
JOIN Premise p            ON p.premiseId     = sc.premiseId
JOIN Region r             ON r.regionId      = p.regionId
JOIN Provider pr          ON pr.providerId   = sc.providerId
GROUP BY mru.readingMonth, r.regionName;

-- Screen 6: open work for an employee's region + provider (no LIMIT 1 / MIN hacks)
CREATE OR REPLACE VIEW vw_EmployeeTaskQueue AS
SELECT  CONCAT('CMP-', c.ticketId)            AS taskRef,
        'Complaint'                           AS taskType,
        CONCAT(u.firstName, ' ', u.lastName)  AS customer,
        p.area,
        c.status,
        p.regionId,
        sc.providerId,
        c.filingDate                          AS taskDate
FROM Complaint c
JOIN ServiceConnection sc ON sc.connectionId = c.connectionId
JOIN Premise p            ON p.premiseId     = sc.premiseId
JOIN Users u              ON u.userId        = p.ownerUserId
WHERE c.status <> 'Resolved'
UNION ALL
SELECT  CONCAT('T-', tr.requestId)            AS taskRef,
        'Water Tanker'                        AS taskType,
        CONCAT(u.firstName, ' ', u.lastName)  AS customer,
        pa.fullAddress                        AS area,
        tr.status,
        pa.regionId,
        r.providerId,
        tr.deliveryDate                       AS taskDate
FROM TankerRequest tr
JOIN vw_PremiseAddress pa ON pa.premiseId    = tr.premiseId
JOIN Users u              ON u.userId        = pa.ownerUserId
JOIN TankerRate r         ON r.tankerRateId  = tr.tankerRateId
WHERE tr.status IN ('Pending','Dispatched');
