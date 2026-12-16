-- Command bonus for barbarian units near a Conqueror.
-- A normal Great General gives +15% within 2 tiles. This adds another +15%,
-- so a Conqueror's leadership is 100% stronger.
INSERT INTO UnitPromotions
	(Type, Description, Help, Sound, CannotBeChosen, PortraitIndex, IconAtlas, PediaType, PediaEntry, CombatPercent)
VALUES
	('PROMOTION_CONQUEROR_COMMAND', 'TXT_KEY_PROMOTION_CONQUEROR_COMMAND', 'TXT_KEY_PROMOTION_CONQUEROR_COMMAND_HELP',
	 'AS2D_IF_LEVELUP', 1, 59, 'ABILITY_ATLAS', 'PEDIA_ATTRIBUTES', 'TXT_KEY_PROMOTION_CONQUEROR_COMMAND', 15);

-- Horde: every escort the script spawns gets this. +100% Combat Strength (double).
-- The script also uses it to recognise which barbarian units belong to the horde.
INSERT INTO UnitPromotions
	(Type, Description, Help, Sound, CannotBeChosen, PortraitIndex, IconAtlas, PediaType, PediaEntry, CombatPercent)
VALUES
	('PROMOTION_CONQUEROR_HORDE', 'TXT_KEY_PROMOTION_CONQUEROR_HORDE', 'TXT_KEY_PROMOTION_CONQUEROR_HORDE_HELP',
	 'AS2D_IF_LEVELUP', 1, 59, 'ABILITY_ATLAS', 'PEDIA_ATTRIBUTES', 'TXT_KEY_PROMOTION_CONQUEROR_HORDE', 100);

-- Siege: improved city attack. Change the 50 to taste.
INSERT INTO UnitPromotions
	(Type, Description, Help, Sound, CannotBeChosen, PortraitIndex, IconAtlas, PediaType, PediaEntry, CityAttack)
VALUES
	('PROMOTION_CONQUEROR_SIEGE', 'TXT_KEY_PROMOTION_CONQUEROR_SIEGE', 'TXT_KEY_PROMOTION_CONQUEROR_SIEGE_HELP',
	 'AS2D_IF_LEVELUP', 1, 59, 'ABILITY_ATLAS', 'PEDIA_ATTRIBUTES', 'TXT_KEY_PROMOTION_CONQUEROR_SIEGE', 50);

INSERT INTO Language_en_US (Tag, Text) VALUES
	('TXT_KEY_PROMOTION_CONQUEROR_COMMAND', 'Conqueror''s Command'),
	('TXT_KEY_PROMOTION_CONQUEROR_COMMAND_HELP', '+15% [ICON_STRENGTH] Combat Strength while near a Conqueror.'),
	('TXT_KEY_PROMOTION_CONQUEROR_HORDE', 'Conqueror''s Horde'),
	('TXT_KEY_PROMOTION_CONQUEROR_HORDE_HELP', '+100% [ICON_STRENGTH] Combat Strength.'),
	('TXT_KEY_PROMOTION_CONQUEROR_SIEGE', 'Conqueror''s Siege'),
	('TXT_KEY_PROMOTION_CONQUEROR_SIEGE_HELP', '+50% [ICON_STRENGTH] Combat Strength when attacking Cities.');