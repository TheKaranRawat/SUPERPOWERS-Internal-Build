-- Shorter movement time (0.25 = a quarter of the time)
UPDATE MovementRates SET TotalTime = TotalTime * 0.25;

-- 4x unit speed during combat
UPDATE ArtDefine_UnitMemberCombats SET MoveRate    = 4 * MoveRate;
UPDATE ArtDefine_UnitMemberCombats SET TurnRateMin = 4 * TurnRateMin WHERE MoveRate > 0;
UPDATE ArtDefine_UnitMemberCombats SET TurnRateMax = 4 * TurnRateMax WHERE MoveRate > 0;

-- 4x projectile speed
UPDATE ArtDefine_UnitMemberCombatWeapons SET ProjectileSpeed = 4 * ProjectileSpeed;