-- =====================================================================
-- mview.sql — Часть 3. Материализованное представление (MATERIALIZED VIEW)
--             и проверка механизма обновления (Часть 4) (ЛР № 3)
-- Предметная область: Система управления проектами (Вариант 11)
-- =====================================================================

DROP MATERIALIZED VIEW IF EXISTS mv_monthly_task_stats;


-- =====================================================================
-- Задание 3. Материализованное представление — mv_monthly_task_stats
--
-- Содержание: ежемесячная аналитическая сводка по проектам и месяцам
-- создания задач — количество созданных и выполненных задач, процент
-- закрытия, плановая и выполненная трудоёмкость (часы), среднее время
-- выполнения закрытых задач (дни), число задач, сданных с опозданием,
-- активность обсуждений (число комментариев) и метка времени расчёта.
--
-- Обоснование материализации:
--   1. Запрос сканирует и агрегирует всю историю таблиц tasks, projects
--      и comments с вычислением временных интервалов (EXTRACT EPOCH) и
--      условных агрегатов (FILTER). При росте базы на сотни тысяч задач
--      многократный пересчёт «на лету» создаёт заметную нагрузку на БД.
--   2. Потребители отчёта — руководители проектов и руководство компании
--      на еженедельных планёрках и ежемесячных ретроспективах; мгновенная
--      актуальность «секунда в секунду» не требуется (в отличие от
--      операционной доски v_task_board).
--   3. Хранение предрасчитанной витрины обеспечивает мгновенное чтение
--      для BI-дашбордов и управленческих отчётов.
-- =====================================================================
CREATE MATERIALIZED VIEW mv_monthly_task_stats AS
WITH task_comments AS (
    SELECT task_id, count(*) AS comments_count
    FROM comments
    GROUP BY task_id
)
SELECT
    p.project_id,
    p.name                                                              AS project,
    p.status                                                            AS project_status,
    date_trunc('month', t.created_at)::date                             AS month,
    count(t.task_id)                                                    AS tasks_created,
    count(t.task_id) FILTER (WHERE t.status = 'done')                   AS tasks_done,
    round(
        100.0 * count(t.task_id) FILTER (WHERE t.status = 'done')
        / NULLIF(count(t.task_id), 0),
        1
    )                                                                   AS done_pct,
    COALESCE(sum(t.estimate_hours), 0)                                  AS planned_hours,
    COALESCE(sum(t.estimate_hours) FILTER (WHERE t.status = 'done'), 0) AS done_hours,
    round(
        avg(EXTRACT(EPOCH FROM t.completed_at - t.created_at) / 86400.0)::numeric,
        1
    )                                                                   AS avg_lead_days,
    count(t.task_id) FILTER (WHERE t.completed_at::date > t.due_date)   AS done_late,
    COALESCE(sum(tc.comments_count), 0)::bigint                         AS comments_count,
    now()::timestamp(0)                                                 AS refreshed_at
FROM tasks t
JOIN projects p        ON p.project_id = t.project_id
LEFT JOIN task_comments tc ON tc.task_id = t.task_id
GROUP BY p.project_id, p.name, p.status, date_trunc('month', t.created_at)::date
WITH DATA;

-- Уникальный индекс по естественному ключу строки (project_id, month)
-- обязателен для неблокирующего обновления REFRESH MATERIALIZED VIEW CONCURRENTLY.
CREATE UNIQUE INDEX uq_mv_monthly_task_stats
    ON mv_monthly_task_stats (project_id, month);


-- =====================================================================
-- Просмотр содержимого материализованного представления
-- =====================================================================
SELECT
    project,
    project_status,
    to_char(month, 'YYYY-MM') AS month,
    tasks_created,
    tasks_done,
    done_pct,
    planned_hours,
    done_hours,
    avg_lead_days,
    done_late,
    comments_count
FROM mv_monthly_task_stats
ORDER BY month, project;


-- =====================================================================
-- Демонстрация свойства снимка и неблокирующего обновления
-- (REFRESH MATERIALIZED VIEW CONCURRENTLY).
--
-- Примечание: REFRESH MATERIALIZED VIEW CONCURRENTLY нельзя выполнять
-- внутри блока транзакции BEGIN...COMMIT, поэтому тестовая задача
-- добавляется, проверяется до/после REFRESH и затем удаляется с
-- повторным REFRESH, чтобы оставить контрольную БД в исходном виде.
-- =====================================================================

-- 1. Состояние «Мобильное приложение» за 2026-10 ДО добавления задачи:
--    tasks_created = 3, planned_hours = 20.0
SELECT project, to_char(month, 'YYYY-MM') AS month, tasks_created, planned_hours, refreshed_at
FROM mv_monthly_task_stats
WHERE project = 'Мобильное приложение'
  AND month = DATE '2026-10-01';

-- 2. Добавляем новую задачу в базовую таблицу tasks (создана в октябре 2026)
INSERT INTO tasks (project_id, title, status, priority, created_at, estimate_hours)
SELECT project_id, 'Тестовая задача для проверки MV', 'todo', 3, TIMESTAMP '2026-10-25 12:00', 14.0
FROM projects
WHERE name = 'Мобильное приложение';

-- 3. Читаем mv_monthly_task_stats ДО обновления:
--    данные НЕ изменились (tasks_created по-прежнему 3, planned_hours = 20.0),
--    так как материализованное представление хранит снимок.
SELECT project, to_char(month, 'YYYY-MM') AS month, tasks_created, planned_hours, refreshed_at
FROM mv_monthly_task_stats
WHERE project = 'Мобильное приложение'
  AND month = DATE '2026-10-01';

-- 4. Выполняем неблокирующее обновление материализованного представления
REFRESH MATERIALIZED VIEW CONCURRENTLY mv_monthly_task_stats;

-- 5. Читаем mv_monthly_task_stats ПОСЛЕ обновления:
--    tasks_created = 4, planned_hours = 34.0 — изменения отразились!
SELECT project, to_char(month, 'YYYY-MM') AS month, tasks_created, planned_hours, refreshed_at
FROM mv_monthly_task_stats
WHERE project = 'Мобильное приложение'
  AND month = DATE '2026-10-01';

-- 6. Убираем тестовую задачу и возвращаем материализованное представление
--    в исходное контрольное состояние
DELETE FROM tasks
WHERE title = 'Тестовая задача для проверки MV';

REFRESH MATERIALIZED VIEW CONCURRENTLY mv_monthly_task_stats;

SELECT project, to_char(month, 'YYYY-MM') AS month, tasks_created, planned_hours
FROM mv_monthly_task_stats
WHERE project = 'Мобильное приложение'
  AND month = DATE '2026-10-01';
