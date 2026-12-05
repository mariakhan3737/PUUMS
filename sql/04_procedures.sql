-- =====================================================================
-- 04_procedures.sql : stored procedures (T-SQL / SQL Server)
-- =====================================================================
USE puums;
GO

-- ---------------------------------------------------------------------
-- Cascading slab charge for N units using tariff version in force on @p_asOf
-- ---------------------------------------------------------------------
CREATE OR ALTER PROCEDURE sp_CalculateCascadingTariff
    @p_providerId INT,
    @p_category   VARCHAR(30),
    @p_asOf       DATE,
    @p_units      DECIMAL(12,2),
    @p_tariffId   INT           OUTPUT,
    @p_charge     DECIMAL(12,2) OUTPUT
AS
BEGIN
    SET NOCOUNT ON;

    SELECT TOP 1 @p_tariffId = tariffId
      FROM Tariff
     WHERE providerId = @p_providerId
       AND consumerCategory = @p_category
       AND effectiveDate <= @p_asOf
     ORDER BY effectiveDate DESC;

    IF @p_tariffId IS NULL
        THROW 50010, 'No tariff in force for this provider/category', 1;

    SELECT @p_charge = COALESCE(SUM(
        (CASE
            WHEN (CASE WHEN @p_units < ISNULL(maxUnits, 999999999) THEN @p_units ELSE ISNULL(maxUnits, 999999999) END)
                 - (CASE WHEN minUnits - 1 > 0 THEN minUnits - 1 ELSE 0 END) > 0
            THEN (CASE WHEN @p_units < ISNULL(maxUnits, 999999999) THEN @p_units ELSE ISNULL(maxUnits, 999999999) END)
                 - (CASE WHEN minUnits - 1 > 0 THEN minUnits - 1 ELSE 0 END)
            ELSE 0
         END) * ratePerUnit
    ), 0)
      FROM TariffSlab
     WHERE tariffId = @p_tariffId;
END;
GO

-- ---------------------------------------------------------------------
-- Billing engine (Screen 18). @p_providerId NULL = all providers.
-- ---------------------------------------------------------------------
CREATE OR ALTER PROCEDURE sp_GenerateMonthlyBills
    @p_month       DATE,
    @p_providerId  INT,
    @p_runByUserId INT,
    @p_generated   INT OUTPUT,
    @p_skipped     INT OUTPUT,
    @p_failed      INT OUTPUT
AS
BEGIN
    SET NOCOUNT ON;

    SET @p_month = DATEFROMPARTS(YEAR(@p_month), MONTH(@p_month), 1);
    SET @p_generated = 0;
    SET @p_skipped = 0;
    SET @p_failed = 0;

    CREATE TABLE #tmp_billing_log (
        lineNo  INT IDENTITY(1,1) PRIMARY KEY,
        message VARCHAR(255)
    );

    DECLARE @v_conn     INT,
            @v_premise  INT,
            @v_consumer VARCHAR(20),
            @v_provider INT,
            @v_utility  VARCHAR(30),
            @v_category VARCHAR(30);

    DECLARE cur CURSOR LOCAL FAST_FORWARD FOR
        SELECT sc.connectionId, sc.premiseId, sc.consumerNo, sc.providerId,
               pr.utilityType, p.premiseType
          FROM ServiceConnection sc
          JOIN Premise  p  ON p.premiseId   = sc.premiseId
          JOIN Provider pr ON pr.providerId = sc.providerId
         WHERE sc.status = 'Active'
           AND (@p_providerId IS NULL OR sc.providerId = @p_providerId)
         ORDER BY sc.providerId, sc.connectionId;

    OPEN cur;
    FETCH NEXT FROM cur INTO @v_conn, @v_premise, @v_consumer, @v_provider, @v_utility, @v_category;

    WHILE @@FETCH_STATUS = 0
    BEGIN
        BEGIN TRY
            IF EXISTS (SELECT 1 FROM Bill WHERE connectionId = @v_conn AND billingMonth = @p_month)
            BEGIN
                SET @p_skipped += 1;
                INSERT INTO #tmp_billing_log (message) VALUES (@v_consumer + ': SKIPPED, already billed');
            END
            ELSE
            BEGIN
                DECLARE @v_units   DECIMAL(12,2) = NULL;
                SELECT @v_units = unitsConsumed
                  FROM vw_MeterReadingUsage
                 WHERE connectionId = @v_conn AND readingMonth = @p_month;

                IF @v_units IS NULL
                BEGIN
                    SET @p_skipped += 1;
                    INSERT INTO #tmp_billing_log (message) VALUES (@v_consumer + ': SKIPPED, no reading');
                END
                ELSE
                BEGIN
                    DECLARE @v_tariff  INT,
                            @v_energy  DECIMAL(12,2),
                            @v_fixed   DECIMAL(10,2),
                            @v_fpaRate DECIMAL(8,2),
                            @v_gstPct  DECIMAL(5,2),
                            @v_fpa     DECIMAL(12,2),
                            @v_gst     DECIMAL(12,2),
                            @v_arrears DECIMAL(12,2) = 0,
                            @v_target  INT,
                            @v_bill    INT,
                            @v_item    INT;

                    BEGIN TRANSACTION;

                    EXEC sp_CalculateCascadingTariff
                         @v_provider, @v_category, @p_month, @v_units,
                         @v_tariff OUTPUT, @v_energy OUTPUT;

                    SELECT @v_fixed = fixedCharges, @v_fpaRate = fpaRate, @v_gstPct = gstPercent
                      FROM Tariff WHERE tariffId = @v_tariff;

                    SET @v_fpa = ROUND(@v_units * @v_fpaRate, 2);
                    SET @v_gst = ROUND((@v_energy + @v_fixed + @v_fpa) * @v_gstPct / 100.0, 2);

                    -- Roll unbilled delivered tankers for THIS premise onto its piped-water connection
                    -- (or first active connection at the premise if it has no piped water).
                    SELECT TOP 1 @v_target = sc2.connectionId
                      FROM ServiceConnection sc2
                      JOIN Provider pr2 ON pr2.providerId = sc2.providerId
                     WHERE sc2.premiseId = @v_premise AND sc2.status = 'Active'
                     ORDER BY CASE WHEN pr2.utilityType = 'Piped Water' THEN 0 ELSE 1 END, sc2.connectionId ASC;

                    IF @v_conn = @v_target
                    BEGIN
                        SELECT @v_arrears = COALESCE(SUM(
                                   trate.baseFlatRate + CASE WHEN tr.urgency = 'Urgent' THEN trate.urgencySurcharge ELSE 0 END
                               ), 0)
                          FROM TankerRequest tr
                          JOIN TankerRate trate ON trate.tankerRateId = tr.tankerRateId
                         WHERE tr.premiseId = @v_premise
                           AND tr.status = 'Delivered'
                           AND tr.isBilled = 0
                           AND DATEFROMPARTS(YEAR(tr.deliveryDate), MONTH(tr.deliveryDate), 1) <= @p_month;
                    END

                    INSERT INTO Bill (billingMonth, issueDate, dueDate, connectionId)
                    VALUES (@p_month,
                            DATEADD(DAY, 1, EOMONTH(@p_month)),
                            DATEADD(DAY, 21, EOMONTH(@p_month)),
                            @v_conn);
                    SET @v_bill = SCOPE_IDENTITY();

                    INSERT INTO BillLineItem (billId, itemNo, chargeType, chargeDescription, units, unitRate)
                    SELECT @v_bill,
                           ROW_NUMBER() OVER (ORDER BY slabNumber),
                           'Slab',
                           CONCAT('Slab ', slabNumber, ' (', minUnits, '-', COALESCE(CAST(maxUnits AS VARCHAR(15)), '+'), ')'),
                           (CASE WHEN @v_units < ISNULL(maxUnits, 999999999) THEN @v_units ELSE ISNULL(maxUnits, 999999999) END)
                           - (CASE WHEN minUnits - 1 > 0 THEN minUnits - 1 ELSE 0 END),
                           ratePerUnit
                      FROM TariffSlab
                     WHERE tariffId = @v_tariff
                       AND (CASE WHEN @v_units < ISNULL(maxUnits, 999999999) THEN @v_units ELSE ISNULL(maxUnits, 999999999) END)
                           - (CASE WHEN minUnits - 1 > 0 THEN minUnits - 1 ELSE 0 END) > 0;

                    SELECT @v_item = COUNT(*) FROM BillLineItem WHERE billId = @v_bill;

                    IF @v_fixed > 0
                    BEGIN
                        SET @v_item += 1;
                        INSERT INTO BillLineItem VALUES (@v_bill, @v_item, 'Fixed', 'Fixed charges', 1, @v_fixed);
                    END
                    IF @v_fpa > 0
                    BEGIN
                        SET @v_item += 1;
                        INSERT INTO BillLineItem VALUES (@v_bill, @v_item, 'FPA', 'Fuel price adjustment (FPA)', @v_units, @v_fpaRate);
                    END
                    IF @v_gst > 0
                    BEGIN
                        SET @v_item += 1;
                        INSERT INTO BillLineItem VALUES (@v_bill, @v_item, 'GST', CONCAT('GST ', @v_gstPct, '%'), 1, @v_gst);
                    END
                    IF @v_arrears > 0
                    BEGIN
                        SET @v_item += 1;
                        INSERT INTO BillLineItem VALUES (@v_bill, @v_item, 'Tanker Arrear', 'Water tanker charges', 1, @v_arrears);
                        UPDATE TankerRequest
                           SET isBilled = 1
                         WHERE premiseId = @v_premise
                           AND status = 'Delivered'
                           AND isBilled = 0
                           AND DATEFROMPARTS(YEAR(deliveryDate), MONTH(deliveryDate), 1) <= @p_month;
                    END

                    COMMIT TRANSACTION;
                    SET @p_generated += 1;
                    INSERT INTO #tmp_billing_log (message)
                    VALUES (@v_consumer + ': OK, Rs. ' + FORMAT(@v_energy + @v_fixed + @v_fpa + @v_gst + @v_arrears, 'N0'));
                END
            END
        END TRY
        BEGIN CATCH
            IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
            SET @p_failed += 1;
            INSERT INTO #tmp_billing_log (message) VALUES (@v_consumer + ': FAILED, ' + ERROR_MESSAGE());
        END CATCH

        FETCH NEXT FROM cur INTO @v_conn, @v_premise, @v_consumer, @v_provider, @v_utility, @v_category;
    END

    CLOSE cur;
    DEALLOCATE cur;

    INSERT INTO BillingRun (billingMonth, providerId, billsGenerated, billsSkipped, billsFailed, runByUserId)
    VALUES (@p_month, @p_providerId, @p_generated, @p_skipped, @p_failed, @p_runByUserId);

    INSERT INTO #tmp_billing_log (message)
    VALUES (CONCAT('Summary: ', @p_generated, ' generated, ', @p_skipped, ' skipped, ', @p_failed, ' failed'));

    SELECT message FROM #tmp_billing_log ORDER BY lineNo;
END;
GO

-- ---------------------------------------------------------------------
-- TRANSACTION SCREEN (Screen 4): consolidated multi-bill payment (OCC)
-- ---------------------------------------------------------------------
CREATE OR ALTER PROCEDURE sp_ProcessPayment
    @p_userId          INT,
    @p_bills           NVARCHAR(MAX),
    @p_amount          DECIMAL(12,2),
    @p_method          VARCHAR(30),
    @p_simulateFailure BIT,
    @p_paymentId       INT          OUTPUT,
    @p_message         VARCHAR(255) OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET @p_paymentId = NULL;

    DECLARE @selected TABLE (billId INT, ver INT);
    INSERT INTO @selected (billId, ver)
    SELECT billId, ver
      FROM OPENJSON(@p_bills) WITH (billId INT '$.billId', ver INT '$.ver');

    BEGIN TRY
        BEGIN TRANSACTION;

        DECLARE @v_selected INT = (SELECT COUNT(*) FROM @selected);
        IF @v_selected = 0
            THROW 50020, 'No bills selected', 1;

        DECLARE @v_valid INT;
        SELECT @v_valid = COUNT(*)
          FROM @selected t
          JOIN vw_BillBalance bb    ON bb.billId       = t.billId
          JOIN ServiceConnection sc ON sc.connectionId = bb.connectionId
          JOIN Premise p            ON p.premiseId     = sc.premiseId
         WHERE p.ownerUserId = @p_userId AND bb.balanceDue > 0 AND bb.occVersion = t.ver;

        IF @v_valid <> @v_selected
            THROW 50021, 'OCC check failed: a selected bill changed since it was loaded', 1;

        DECLARE @v_outstanding DECIMAL(12,2);
        SELECT @v_outstanding = SUM(bb.balanceDue)
          FROM @selected t JOIN vw_BillBalance bb ON bb.billId = t.billId;

        IF @p_amount <= 0 OR @p_amount > @v_outstanding
            THROW 50022, 'Amount must be > 0 and cannot exceed the selected outstanding balance', 1;

        INSERT INTO Payment (paymentMethod) VALUES (@p_method);
        SET @p_paymentId = SCOPE_IDENTITY();

        DECLARE @v_remaining DECIMAL(12,2) = @p_amount,
                @v_bill      INT,
                @v_ver       INT,
                @v_due       DECIMAL(12,2),
                @v_alloc     DECIMAL(12,2);

        DECLARE cur CURSOR LOCAL FAST_FORWARD FOR
            SELECT t.billId, t.ver, bb.balanceDue
              FROM @selected t
              JOIN vw_BillBalance bb ON bb.billId = t.billId
             ORDER BY bb.dueDate, t.billId;

        OPEN cur;
        FETCH NEXT FROM cur INTO @v_bill, @v_ver, @v_due;
        WHILE @@FETCH_STATUS = 0 AND @v_remaining > 0
        BEGIN
            SET @v_alloc = CASE WHEN @v_remaining < @v_due THEN @v_remaining ELSE @v_due END;
            INSERT INTO PaymentAllocation (paymentId, billId, allocatedAmount)
            VALUES (@p_paymentId, @v_bill, @v_alloc);

            UPDATE Bill
               SET occVersion = occVersion + 1
             WHERE billId = @v_bill AND occVersion = @v_ver;
            IF @@ROWCOUNT = 0
                THROW 50023, 'OCC conflict while updating bill', 1;

            SET @v_remaining -= @v_alloc;
            FETCH NEXT FROM cur INTO @v_bill, @v_ver, @v_due;
        END
        CLOSE cur;
        DEALLOCATE cur;

        IF @p_simulateFailure = 1
            THROW 50024, 'Simulated network drop before COMMIT', 1;

        COMMIT TRANSACTION;
        SET @p_message = 'COMMIT: TXN-' + RIGHT('00000' + CAST(@p_paymentId AS VARCHAR(10)), 5) + ' successful';
    END TRY
    BEGIN CATCH
        DECLARE @v_err VARCHAR(255) = ERROR_MESSAGE();
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        INSERT INTO PaymentAttemptLog (userId, attemptedAmount, paymentMethod, errorReason)
        VALUES (@p_userId, CASE WHEN @p_amount > 0.01 THEN @p_amount ELSE 0.01 END, @p_method, @v_err);
        SET @p_paymentId = NULL;
        SET @p_message   = 'ROLLBACK: ' + @v_err;
    END CATCH
END;
GO

-- ---------------------------------------------------------------------
-- Assign an available tanker of matching capacity (UPDLOCK on both)
-- ---------------------------------------------------------------------
CREATE OR ALTER PROCEDURE sp_AssignTanker
    @p_requestId INT,
    @p_vehicleNo VARCHAR(15),
    @p_message   VARCHAR(255) OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    BEGIN TRY
        BEGIN TRANSACTION;

        DECLARE @v_reqCap INT = NULL;
        SELECT @v_reqCap = r.capacityLiters
          FROM TankerRequest tr WITH (UPDLOCK, ROWLOCK)
          JOIN TankerRate r ON r.tankerRateId = tr.tankerRateId
         WHERE tr.requestId = @p_requestId AND tr.status = 'Pending';

        IF @v_reqCap IS NULL
            THROW 50030, 'Request is not pending', 1;

        IF NOT EXISTS (
            SELECT 1 FROM Tanker WITH (UPDLOCK, ROWLOCK)
             WHERE vehicleNo = @p_vehicleNo
               AND status = 'Available'
               AND capacityLiters = @v_reqCap
               AND driverUserId IS NOT NULL
        )
            THROW 50031, 'Tanker not available, has no driver, or wrong capacity', 1;

        UPDATE TankerRequest
           SET vehicleNo = @p_vehicleNo, status = 'Dispatched'
         WHERE requestId = @p_requestId;

        COMMIT TRANSACTION;
        SET @p_message = 'Dispatched';
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        SET @p_message = 'ROLLBACK: ' + ERROR_MESSAGE();
    END CATCH
END;
GO

-- ---------------------------------------------------------------------
-- Admin creates Users + EmployeeProfile atomically (Screen 12)
-- ---------------------------------------------------------------------
CREATE OR ALTER PROCEDURE sp_ProvisionEmployee
    @p_firstName    VARCHAR(50),
    @p_lastName     VARCHAR(50),
    @p_phone        VARCHAR(15),
    @p_email        VARCHAR(100),
    @p_jobTitle     VARCHAR(30),
    @p_providerId   INT,
    @p_regionId     INT,
    @p_passwordHash VARCHAR(255),
    @p_role         VARCHAR(30),
    @p_userId       INT OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    BEGIN TRY
        BEGIN TRANSACTION;
        INSERT INTO Users (firstName, lastName, phone, email, passwordHash, role)
        VALUES (@p_firstName, @p_lastName, @p_phone, @p_email, @p_passwordHash, @p_role);
        SET @p_userId = SCOPE_IDENTITY();

        INSERT INTO EmployeeProfile (userId, jobTitle, providerId, regionId)
        VALUES (@p_userId, @p_jobTitle, @p_providerId, @p_regionId);
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH
END;
GO

-- ---------------------------------------------------------------------
-- Citizen self-registration: Users + primary Premise (Screen 2)
-- ---------------------------------------------------------------------
CREATE OR ALTER PROCEDURE sp_RegisterCitizen
    @p_cnic         CHAR(15),
    @p_firstName    VARCHAR(50),
    @p_lastName     VARCHAR(50),
    @p_phone        VARCHAR(15),
    @p_email        VARCHAR(100),
    @p_passwordHash VARCHAR(255),
    @p_houseNo      VARCHAR(20),
    @p_street       VARCHAR(60),
    @p_area         VARCHAR(60),
    @p_regionId     INT,
    @p_premiseType  VARCHAR(30)
AS
BEGIN
    SET NOCOUNT ON;
    BEGIN TRY
        BEGIN TRANSACTION;
        INSERT INTO Users (cnic, firstName, lastName, phone, email, passwordHash, role)
        VALUES (@p_cnic, @p_firstName, @p_lastName, @p_phone, @p_email, @p_passwordHash, 'Citizen');
        DECLARE @v_uid INT = SCOPE_IDENTITY();

        INSERT INTO Premise (houseNo, street, area, premiseType, ownerUserId, regionId)
        VALUES (@p_houseNo, @p_street, @p_area, @p_premiseType, @v_uid, @p_regionId);
        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH
END;
GO
