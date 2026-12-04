-- =====================================================================
-- views_demo.sql — демонстрация работы обычных представлений (Часть 2)
--
-- Запускать после views.sql.
-- Примечание: в разделе 2.3 две команды намеренно нарушают
-- WITH CHECK OPTION и завершаются с ошибкой PostgreSQL (SQLSTATE 44000)
-- — запускать без ON_ERROR_STOP.
-- Все успешные тестовые изменения откатываются (ROLLBACK), чтобы
-- сохранить контрольное состояние базы данных.
-- =====================================================================


-- =====================================================================
-- 2.1. Операционное представление v_task_board:
-- демонстрация того, как изменение исходных таблиц (tasks и comments)
-- немедленно отражается при следующем обращении к представлению.
-- =====================================================================
BEGIN;

-- Состояние задачи «Интеграция со службой доставки» ДО изменений:
-- статус = todo, исполнитель не назначен, комментариев = 0
SELECT project, task, status, priority, assignee, assignee_role, comments_count, last_comment_at
FROM v_task_board
WHERE project = 'Интернет-магазин'
  AND task = 'Интеграция со службой доставки';

-- Изменяем исходные таблицы: назначаем Сидорова, берём задачу в работу
-- и добавляем комментарий
UPDATE tasks
SET assignee_id = (SELECT user_id FROM users WHERE email = 'sidorov@gmail.com'),
    status      = 'in_progress'
WHERE project_id = (SELECT project_id FROM projects WHERE name = 'Интернет-магазин')
  AND title = 'Интеграция со службой доставки';

INSERT INTO comments (task_id, author_id, body, created_at)
SELECT t.task_id,
       u.user_id,
       'Получил API-ключи службы доставки, начинаю интеграцию',
       TIMESTAMP '2026-11-10 11:30'
FROM tasks t
JOIN projects p ON p.project_id = t.project_id
JOIN users u    ON u.email = 'sidorov@gmail.com'
WHERE p.name = 'Интернет-магазин'
  AND t.title = 'Интеграция со службой доставки';

-- Состояние в v_task_board ПОСЛЕ изменений:
-- обновились status, assignee, assignee_role (подтянулась из project_members),
-- comments_count = 1 и last_comment_at
SELECT project, task, status, priority, assignee, assignee_role, comments_count, last_comment_at
FROM v_task_board
WHERE project = 'Интернет-магазин'
  AND task = 'Интеграция со службой доставки';

ROLLBACK;

-- После ROLLBACK представление снова возвращает исходные значения
SELECT project, task, status, assignee, comments_count
FROM v_task_board
WHERE project = 'Интернет-магазин'
  AND task = 'Интеграция со службой доставки';


-- =====================================================================
-- 2.2. Аналитическое представление v_task_contribution:
-- использование в других запросах с дополнительной фильтрацией и
-- вычислениями.
-- =====================================================================

-- Запрос 2.2а (дополнительная фильтрация):
-- ключевые (самые «тяжёлые») задачи активных проектов, на каждую из
-- которых приходится не менее 15% плановой трудоёмкости своего проекта
SELECT
    project,
    hours_rank,
    task,
    status,
    COALESCE(assignee, '— не назначена —') AS assignee,
    task_hours,
    project_hours,
    project_share_pct
FROM v_task_contribution
WHERE project_status = 'active'
  AND project_share_pct >= 15.0
ORDER BY project, project_share_pct DESC;

-- Запрос 2.2б (дополнительная агрегация и вычисления):
-- вклад каждого исполнителя в общий объём работ своего активного проекта
-- (сколько задач, часов, какой % от бюджета проекта и сколько часов ещё открыто)
SELECT
    project,
    COALESCE(assignee, '— не назначена —')                          AS assignee,
    count(*)                                                        AS tasks_count,
    sum(task_hours)                                                 AS assignee_hours,
    round(100.0 * sum(task_hours) / NULLIF(max(project_hours), 0), 1) AS project_share_pct,
    COALESCE(sum(task_hours) FILTER (WHERE status <> 'done'), 0)    AS open_hours,
    round(
        100.0 * COALESCE(sum(task_hours) FILTER (WHERE status <> 'done'), 0)
        / NULLIF(sum(task_hours), 0),
        1
    )                                                               AS open_of_own_pct
FROM v_task_contribution
WHERE project_status = 'active'
GROUP BY project, assignee
ORDER BY project, assignee_hours DESC;


-- =====================================================================
-- 2.3. Изменение данных через представление v_open_tasks
-- с использованием WITH CHECK OPTION.
-- =====================================================================

-- 2.3а. Успешное изменение через представление:
-- переводим задачу «Настроить push-уведомления» из todo в in_progress,
-- задаём приоритет 2 и оценку 10.0 ч — условие status IN ('todo','in_progress','review')
-- соблюдено, изменение проходит успешно.
BEGIN;

SELECT task_id, title, status, priority, estimate_hours
FROM v_open_tasks
WHERE title = 'Настроить push-уведомления';

UPDATE v_open_tasks
SET status         = 'in_progress',
    priority       = 2,
    estimate_hours = 10.0
WHERE title = 'Настроить push-уведомления'
RETURNING task_id, title, status, priority, estimate_hours;

-- Проверяем, что изменение записалось в базовую таблицу tasks
SELECT task_id, title, status, priority, estimate_hours
FROM tasks
WHERE title = 'Настроить push-уведомления';

ROLLBACK;


-- 2.3б. Отклонение изменения, нарушающего условие отбора (WITH CHECK OPTION):
-- попытка закрыть задачу («Написать тест-кейсы») через v_open_tasks.
-- Поле completed_at заполнено корректно, чтобы НЕ сработал CHECK таблицы
-- chk_tasks_completed — срабатывает именно WITH CHECK OPTION представления!
-- Ожидаемая ошибка:
--   ERROR: new row violates check option for view "v_open_tasks" (SQLSTATE 44000)
UPDATE v_open_tasks
SET status       = 'done',
    completed_at = TIMESTAMP '2026-11-15 17:00'
WHERE title = 'Написать тест-кейсы';

-- 2.3в. Аналогично отклоняется INSERT завершённой задачи через v_open_tasks:
-- Ожидаемая ошибка:
--   ERROR: new row violates check option for view "v_open_tasks" (SQLSTATE 44000)
INSERT INTO v_open_tasks (project_id, title, status, priority, estimate_hours, completed_at)
SELECT project_id, 'Сразу закрытая задача', 'done', 3, 4.0, now()
FROM projects
WHERE name = 'Мобильное приложение';

-- Подтверждаем, что строка «Написать тест-кейсы» не изменилась
SELECT task_id, title, status, completed_at
FROM v_open_tasks
WHERE title = 'Написать тест-кейсы';
