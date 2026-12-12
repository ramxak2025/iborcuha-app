CREATE FUNCTION material_category_key(label text) RETURNS text
LANGUAGE sql IMMUTABLE STRICT AS $$
  SELECT lower(translate(label, 'АБВГДЕЁЖЗИЙКЛМНОПРСТУФХЦЧШЩЪЫЬЭЮЯ',
    'абвгдеёжзийклмнопрстуфхцчшщъыьэюя'))
$$;

CREATE FUNCTION legacy_material_category_parts(label text) RETURNS text[]
LANGUAGE sql IMMUTABLE STRICT AS $$
  SELECT CASE btrim(regexp_replace(translate(material_category_key(label), 'ё', 'е'), '[[:space:][:punct:]]+', ' ', 'g'))
    WHEN '' THEN CASE WHEN btrim(label) = '' THEN NULL ELSE ARRAY[label] END
    WHEN 'без категории' THEN NULL
    WHEN 'стойка' THEN ARRAY['Стойка']
    WHEN 'стойка броски' THEN ARRAY['Стойка','Броски']
    WHEN 'броски' THEN ARRAY['Стойка','Броски']
    WHEN 'стойка проходы в ноги' THEN ARRAY['Стойка','Проходы в ноги']
    WHEN 'стойка проход в ноги' THEN ARRAY['Стойка','Проходы в ноги']
    WHEN 'проходы в ноги' THEN ARRAY['Стойка','Проходы в ноги']
    WHEN 'проход в ноги' THEN ARRAY['Стойка','Проходы в ноги']
    WHEN 'стойка защита в стойке' THEN ARRAY['Стойка','Защита в стойке']
    WHEN 'защита в стойке' THEN ARRAY['Стойка','Защита в стойке']
    WHEN 'гард' THEN ARRAY['Гард']
    WHEN 'гард проходы гарда' THEN ARRAY['Гард','Проходы гарда']
    WHEN 'гард проходы' THEN ARRAY['Гард','Проходы гарда']
    WHEN 'проходы гарда' THEN ARRAY['Гард','Проходы гарда']
    WHEN 'проход гарда' THEN ARRAY['Гард','Проходы гарда']
    WHEN 'пасс гарда' THEN ARRAY['Гард','Проходы гарда']
    WHEN 'пассы гарда' THEN ARRAY['Гард','Проходы гарда']
    WHEN 'гард игра снизу' THEN ARRAY['Гард','Игра снизу']
    WHEN 'гард работа снизу' THEN ARRAY['Гард','Игра снизу']
    WHEN 'игра снизу' THEN ARRAY['Гард','Игра снизу']
    WHEN 'работа снизу' THEN ARRAY['Гард','Игра снизу']
    WHEN 'позиции' THEN ARRAY['Позиции']
    WHEN 'позиции удержания' THEN ARRAY['Позиции','Удержания']
    WHEN 'удержания' THEN ARRAY['Позиции','Удержания']
    WHEN 'позиции выходы из удержаний' THEN ARRAY['Позиции','Выходы из удержаний']
    WHEN 'выходы из удержаний' THEN ARRAY['Позиции','Выходы из удержаний']
    WHEN 'позиции переходы' THEN ARRAY['Позиции','Переходы']
    WHEN 'переходы' THEN ARRAY['Позиции','Переходы']
    WHEN 'болевые' THEN ARRAY['Болевые']
    WHEN 'болевой' THEN ARRAY['Болевые']
    WHEN 'болевой прием' THEN ARRAY['Болевые']
    WHEN 'болевые приемы' THEN ARRAY['Болевые']
    WHEN 'болевые на руки' THEN ARRAY['Болевые','На руки']
    WHEN 'болевые приемы на руки' THEN ARRAY['Болевые','На руки']
    WHEN 'на руки' THEN ARRAY['Болевые','На руки']
    WHEN 'болевые на ноги' THEN ARRAY['Болевые','На ноги']
    WHEN 'болевые приемы на ноги' THEN ARRAY['Болевые','На ноги']
    WHEN 'на ноги' THEN ARRAY['Болевые','На ноги']
    WHEN 'удушающие' THEN ARRAY['Удушающие']
    WHEN 'удушающий' THEN ARRAY['Удушающие']
    WHEN 'удушающий прием' THEN ARRAY['Удушающие']
    WHEN 'удушающие приемы' THEN ARRAY['Удушающие']
    WHEN 'техника' THEN ARRAY['Техника']
    WHEN 'физподготовка' THEN ARRAY['Физподготовка']
    WHEN 'офп' THEN ARRAY['Физподготовка']
    WHEN 'физическая подготовка' THEN ARRAY['Физподготовка']
    WHEN 'физ подготовка' THEN ARRAY['Физподготовка']
    WHEN 'разборы' THEN ARRAY['Разборы']
    ELSE ARRAY[label]
  END
$$;

CREATE TABLE material_categories (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    coach_id uuid NOT NULL REFERENCES accounts(id),
    parent_id uuid,
    name text NOT NULL,
    position integer NOT NULL CHECK (position >= 0),
    UNIQUE (id,coach_id),
    FOREIGN KEY (parent_id,coach_id) REFERENCES material_categories(id,coach_id) ON DELETE CASCADE,
    CHECK (parent_id IS DISTINCT FROM id)
);
CREATE UNIQUE INDEX material_category_sibling_name ON material_categories(coach_id,parent_id,material_category_key(name))
    NULLS NOT DISTINCT;
CREATE INDEX material_category_parent ON material_categories(parent_id);

CREATE VIEW material_category_paths AS
SELECT c.*, CASE WHEN p.id IS NULL THEN c.name ELSE p.name || ' / ' || c.name END AS path
FROM material_categories c LEFT JOIN material_categories p ON p.id=c.parent_id AND p.coach_id=c.coach_id;

CREATE TABLE material_category_redirects (
    coach_id uuid NOT NULL REFERENCES accounts(id),
    label_key text NOT NULL,
    category_id uuid,
    PRIMARY KEY (coach_id,label_key),
    FOREIGN KEY (category_id,coach_id) REFERENCES material_categories(id,coach_id) ON DELETE SET NULL (category_id)
);
CREATE INDEX material_category_redirect_target ON material_category_redirects(category_id);

ALTER TABLE materials ADD COLUMN category_id uuid,
    ADD FOREIGN KEY (category_id,coach_id) REFERENCES material_categories(id,coach_id);
CREATE INDEX materials_category ON materials(category_id) WHERE category_id IS NOT NULL;

CREATE TEMP TABLE legacy_material_categories ON COMMIT DROP AS
SELECT id,coach_id,legacy_material_category_parts(category) AS parts FROM materials;

WITH roots AS (
    SELECT coach_id,min(parts[1] COLLATE "C") AS name
    FROM legacy_material_categories WHERE parts IS NOT NULL
    GROUP BY coach_id,material_category_key(parts[1])
)
INSERT INTO material_categories (coach_id,name,position)
SELECT coach_id,name,row_number() OVER (PARTITION BY coach_id ORDER BY name COLLATE "C") - 1 FROM roots;

WITH children AS (
    SELECT l.coach_id,p.id AS parent_id,min(l.parts[2] COLLATE "C") AS name
    FROM legacy_material_categories l JOIN material_categories p ON p.coach_id=l.coach_id
      AND p.parent_id IS NULL AND material_category_key(p.name)=material_category_key(l.parts[1])
    WHERE l.parts[2] IS NOT NULL
    GROUP BY l.coach_id,p.id,material_category_key(l.parts[2])
)
INSERT INTO material_categories (coach_id,parent_id,name,position)
SELECT coach_id,parent_id,name,row_number() OVER (PARTITION BY parent_id ORDER BY name COLLATE "C") - 1 FROM children;

UPDATE materials m SET category_id=COALESCE(c.id,p.id)
FROM legacy_material_categories l
JOIN material_categories p ON p.coach_id=l.coach_id AND p.parent_id IS NULL
    AND material_category_key(p.name)=material_category_key(l.parts[1])
LEFT JOIN material_categories c ON c.parent_id=p.id AND c.coach_id=p.coach_id
    AND material_category_key(c.name)=material_category_key(l.parts[2])
WHERE m.id=l.id;

CREATE TABLE group_practice_materials (
    group_id uuid NOT NULL,
    coach_id uuid NOT NULL,
    practice_date date NOT NULL,
    material_id uuid NOT NULL,
    position integer NOT NULL CHECK (position >= 0),
    PRIMARY KEY (group_id,practice_date,material_id),
    UNIQUE (group_id,practice_date,position),
    FOREIGN KEY (group_id,coach_id) REFERENCES training_groups(id,coach_id),
    FOREIGN KEY (material_id,coach_id) REFERENCES materials(id,coach_id) ON DELETE CASCADE
);
CREATE INDEX group_practice_material_lookup ON group_practice_materials(material_id);
