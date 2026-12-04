-- =====================================================================
-- analytics.sql — Часть 1. Аналитические запросы (ЛР № 3)
-- Предметная область: Система управления проектами (Вариант 11)
-- База данных: ЛР № 1 + ЛР № 2 (после выполнения dml.sql)
-- =====================================================================


-- =====================================================================
-- Задание 1.1. Сравнение объектов
--
-- Задача: сформировать рейтинг задач внутри каждого проекта по плановой
-- трудоёмкости (estimate_hours по убыванию), чтобы руководитель видел
-- самые ресурсоёмкие задачи проекта.
--
-- Особенности реализации:
--   * PARTITION BY t.project_id — рейтинг строится независимо внутри
--     каждого проекта;
--   * DENSE_RANK() и RANK() — задачи с одинаковой оценкой получают
--     одинаковое место (DENSE_RANK — без пропусков номеров, RANK — с
--     пропуском следующих мест, для наглядного сравнения);
--   * ORDER BY t.estimate_hours DESC NULLS LAST — неоценённые задачи
--     (estimate_hours IS NULL) не попадают на 1-е место и остаются в
--     конце списка своего проекта;
--   * CASE WHEN t.estimate_hours IS NOT NULL ... END — задачам без
--     оценки не присваивается фиктивное место (важно, например, для
--     проекта «CRM-система», где не оценена ни одна задача), тогда как
--     задача с нулевой оценкой (0.0 ч) получает реальное место.
-- =====================================================================
SELECT
    p.name                                                              AS project,
    t.title                                                             AS task,
    t.status,
    t.estimate_hours,
    CASE
        WHEN t.estimate_hours IS NOT NULL THEN
            DENSE_RANK() OVER (
                PARTITION BY t.project_id
                ORDER BY t.estimate_hours DESC NULLS LAST
            )
    END                                                                 AS dense_place,
    CASE
        WHEN t.estimate_hours IS NOT NULL THEN
            RANK() OVER (
                PARTITION BY t.project_id
                ORDER BY t.estimate_hours DESC NULLS LAST
            )
    END                                                                 AS rank_place,
    CASE
        WHEN t.estimate_hours IS NULL THEN 'не оценена'
        ELSE 'оценена'
    END                                                                 AS estimate_state
FROM tasks t
JOIN projects p ON p.project_id = t.project_id
ORDER BY p.name, t.estimate_hours DESC NULLS LAST, t.task_id;


-- =====================================================================
-- Задание 1.2. Анализ последовательности событий
--
-- Задача: для каждого исполнителя проанализировать последовательность
-- завершённых задач во времени — определить интервал (в днях) между
-- последовательными сдачами задач и изменение плановой трудоёмкости
-- по сравнению с предыдущей завершённой задачей того же сотрудника.
--
-- Особенности реализации:
--   * Именованное окно w: PARTITION BY t.assignee_id
--     ORDER BY t.completed_at, t.task_id — однозначный детерминированный
--     порядок даже при совпадении времени завершения двух задач;
--   * LAG(...) OVER w — обращение к предыдущему событию сотрудника;
--   * Первая завершённая задача каждого сотрудника (и единственная
--     задача у сотрудников с 1 закрытой задачей) сохраняется в результате:
--     prev_task, days_since_prev и hours_diff равны NULL.
-- =====================================================================
SELECT
    u.full_name                                                         AS employee,
    ROW_NUMBER() OVER w                                                 AS seq_no,
    p.name                                                              AS project,
    t.title                                                             AS task,
    t.completed_at::date                                                AS completed_date,
    LAG(t.title) OVER w                                                 AS prev_task,
    LAG(t.completed_at::date) OVER w                                    AS prev_completed_date,
    round(
        EXTRACT(EPOCH FROM t.completed_at - LAG(t.completed_at) OVER w) / 86400.0,
        1
    )                                                                   AS days_since_prev,
    t.estimate_hours,
    t.estimate_hours - LAG(t.estimate_hours) OVER w                     AS hours_diff
FROM tasks t
JOIN users u    ON u.user_id = t.assignee_id
JOIN projects p ON p.project_id = t.project_id
WHERE t.status = 'done'
WINDOW w AS (PARTITION BY t.assignee_id ORDER BY t.completed_at, t.task_id)
ORDER BY u.full_name, t.completed_at, t.task_id;


-- =====================================================================
-- Задание 1.3. Анализ вклада отдельных операций
--
-- Задача: для каждой оценённой задачи определить её вклад в общий
-- плановый объём работ своего проекта и в общий портфель всех проектов
-- компании, а также накопленную долю в проекте (Парето-анализ), сохраняя
-- детализацию на уровне отдельных задач.
--
-- Особенности реализации:
--   * Каждая задача остаётся отдельной строкой (без схлопывания GROUP BY);
--   * SUM(t.estimate_hours) OVER (PARTITION BY t.project_id) — общий
--     объём часов проекта;
--   * SUM(t.estimate_hours) OVER () — общий объём часов всех проектов;
--   * Накопленный вклад внутри проекта вычисляется по убыванию оценки
--     с однозначной рамкой ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
--     и детерминированной сортировкой (estimate_hours DESC, task_id);
--   * NULLIF(..., 0) защищает от деления на ноль.
-- =====================================================================
SELECT
    p.name                                                              AS project,
    t.title                                                             AS task,
    t.status,
    t.estimate_hours                                                    AS task_hours,
    SUM(t.estimate_hours) OVER (PARTITION BY t.project_id)              AS project_hours,
    round(
        100.0 * t.estimate_hours
        / NULLIF(SUM(t.estimate_hours) OVER (PARTITION BY t.project_id), 0),
        1
    )                                                                   AS project_share_pct,
    round(
        100.0 * SUM(t.estimate_hours) OVER (
            PARTITION BY t.project_id
            ORDER BY t.estimate_hours DESC, t.task_id
            ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
        )
        / NULLIF(SUM(t.estimate_hours) OVER (PARTITION BY t.project_id), 0),
        1
    )                                                                   AS cumulative_project_pct,
    SUM(t.estimate_hours) OVER ()                                       AS total_all_projects_hours,
    round(
        100.0 * t.estimate_hours
        / NULLIF(SUM(t.estimate_hours) OVER (), 0),
        2
    )                                                                   AS company_share_pct
FROM tasks t
JOIN projects p ON p.project_id = t.project_id
WHERE t.estimate_hours IS NOT NULL
ORDER BY p.name, t.estimate_hours DESC, t.task_id;
