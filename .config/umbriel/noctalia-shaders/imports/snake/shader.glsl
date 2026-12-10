// Native Umbriel Snake Cursor
//
// Import as a cursor effect with radius = 0. This version uses Umbriel's
// documented per-effect previous result to retain the visible snake between
// 100 ms simulation steps. Five compact state pixels store the five logical
// cell coordinates, so only the one saved snake is ever advanced by the shader.

const float CELL_SIZE = 20.0;
const float STEP_SECONDS = 0.10;
const float RANDOM_MOVE_CHANCE = 0.18;
const bool RESPAWN_ON_CURSOR_HIT = false;
const float IDLE_SECONDS = 10.0;
const float IDLE_STEP_LIMIT = IDLE_SECONDS / STEP_SECONDS;
const float FOOD_EDGE_MARGIN_CELLS = 2.0;
const float MARKER_PHASES = 4.0;
const float MARKER_MIN_BLUE = 0.10;
const float MARKER_BLUE_RANGE = 0.40;
const float MARKER_SIGNATURE_RED = 0.013;
const float MARKER_STATUS_BASE = 0.020;
const float MARKER_STATUS_STEP = 0.020;
const float STATE_MIN = 0.08;
const float STATE_RANGE = 0.84;
const float BODY_STATE_TAG_BASE = 0.20;
const float BODY_STATE_TAG_STEP = 0.15;

float snake_hash(float value) {
    return fract(sin(value * 12.9898 + 78.233) * 43758.5453);
}

bool snake_same(vec2 a, vec2 b) {
    return abs(a.x - b.x) < 0.5 && abs(a.y - b.y) < 0.5;
}

bool snake_inside(vec2 cell, vec2 board) {
    return cell.x >= 0.0 && cell.y >= 0.0
        && cell.x < board.x && cell.y < board.y;
}

vec2 snake_cell_uv(vec2 cell, vec2 size) {
    return ((cell + vec2(0.5)) * CELL_SIZE) / size;
}

vec3 snake_body_colour(float segment) {
    float shade = (segment - 1.0) / 4.0;
    return mix(vec3(0.34, 1.00, 0.22), vec3(0.03, 0.38, 0.08), shade);
}

vec3 snake_head_colour(float phaseCode) {
    // A barely visible blue-channel code identifies the last applied step.
    return snake_body_colour(1.0)
        + vec3(0.0, 0.0, 0.025 + phaseCode * 0.004);
}

vec4 snake_marker_colour(float phaseCode, bool stateValid) {
    // One small non-green pixel stores the last applied step. The tiny red
    // signature lets a second in-place cursor pass recognize the first pass;
    // green stores whether the five coordinate registers are valid.
    float status = stateValid ? 1.0 : 0.0;
    return vec4(
        MARKER_SIGNATURE_RED,
        MARKER_STATUS_BASE + status * MARKER_STATUS_STEP,
        MARKER_MIN_BLUE + (phaseCode + 0.5) / MARKER_PHASES * MARKER_BLUE_RANGE,
        1.0
    );
}

vec2 snake_body_state_uv(float segment, vec2 size) {
    // x=3..7 on the first row; x=0..2 remain marker, idle, and food state.
    return (vec2(2.5 + segment, 0.5)) / size;
}

vec4 snake_body_state_colour(vec2 cell, float segment, vec2 board) {
    return vec4(
        (cell.x + 0.5) / board.x,
        (cell.y + 0.5) / board.y,
        BODY_STATE_TAG_BASE + segment * BODY_STATE_TAG_STEP,
        1.0
    );
}

bool snake_body_state_valid(vec4 state, float segment) {
    return abs(state.b - (BODY_STATE_TAG_BASE + segment * BODY_STATE_TAG_STEP)) < 0.06;
}

vec2 snake_decode_body_state(vec4 state, vec2 board) {
    return clamp(
        floor(state.rg * board),
        vec2(0.0),
        board - vec2(1.0)
    );
}

vec4 snake_idle_state_colour(float idleSteps) {
    float idleCode = STATE_MIN + (idleSteps + 0.5) / (IDLE_STEP_LIMIT + 1.0) * STATE_RANGE;
    return vec4(0.0, 0.0, idleCode, 1.0);
}

vec4 snake_food_state_colour(bool active, vec2 target, vec2 board) {
    if (!active) return vec4(0.0, 0.0, 0.0, 1.0);
    float xCode = STATE_MIN + (target.x + 0.5) / board.x * STATE_RANGE;
    float yCode = STATE_MIN + (target.y + 0.5) / board.y * STATE_RANGE;
    return vec4(xCode, yCode, 1.0, 1.0);
}

vec2 snake_decode_state_cell(vec2 encoded, vec2 board) {
    return clamp(
        floor((encoded - vec2(STATE_MIN)) / STATE_RANGE * board),
        vec2(0.0),
        board - vec2(1.0)
    );
}

float snake_decode_idle(float encoded) {
    return clamp(
        floor((encoded - STATE_MIN) / STATE_RANGE * (IDLE_STEP_LIMIT + 1.0)),
        0.0,
        IDLE_STEP_LIMIT
    );
}

bool snake_pointer_moving() {
    // Referencing the history array makes Umbriel retain motion samples and
    // populate umbriel_pointer_count for this cursor effect.
    for (int i = 0; i < 8; ++i) {
        if (i < umbriel_pointer_count && umbriel_pointer_history[i].z < 0.35) return true;
    }
    return false;
}

bool snake_marker_signature(vec4 marker) {
    return abs(marker.r - MARKER_SIGNATURE_RED) < 0.008
        && marker.g >= MARKER_STATUS_BASE - 0.008
        && marker.g <= MARKER_STATUS_BASE + 3.0 * MARKER_STATUS_STEP + 0.008
        && marker.b >= MARKER_MIN_BLUE
        && marker.b <= MARKER_MIN_BLUE + MARKER_BLUE_RANGE;
}

float snake_marker_status(vec4 marker) {
    return clamp(
        floor((marker.g - MARKER_STATUS_BASE) / MARKER_STATUS_STEP + 0.5),
        0.0,
        3.0
    );
}

bool snake_marker_state_valid(vec4 marker) {
    if (!snake_marker_signature(marker)) return false;
    return mod(snake_marker_status(marker), 2.0) > 0.5;
}

float snake_marker_phase(vec4 marker) {
    if (!snake_marker_signature(marker)) return -1.0;
    return floor((marker.b - MARKER_MIN_BLUE) / MARKER_BLUE_RANGE * MARKER_PHASES);
}

float snake_previous_marker(vec2 size) {
    return snake_marker_phase(umbriel_sample_previous(vec2(0.5) / size));
}

bool snake_body_contains(vec2 cell, vec2 body2, vec2 body3, vec2 body4, vec2 body5) {
    return snake_same(cell, body2)
        || snake_same(cell, body3)
        || snake_same(cell, body4)
        || snake_same(cell, body5);
}

vec2 snake_previous_direction(vec2 head, vec2 neck) {
    vec2 difference = head - neck;
    if (abs(difference.x) >= 0.5) return difference.x > 0.0 ? vec2(1.0, 0.0) : vec2(-1.0, 0.0);
    if (abs(difference.y) >= 0.5) return difference.y > 0.0 ? vec2(0.0, 1.0) : vec2(0.0, -1.0);
    return vec2(1.0, 0.0);
}

vec2 snake_food_candidate(float seed, float index, vec2 board) {
    if (index >= 28.0) {
        if (index == 28.0) return vec2(FOOD_EDGE_MARGIN_CELLS);
        if (index == 29.0) return vec2(board.x - 1.0 - FOOD_EDGE_MARGIN_CELLS, FOOD_EDGE_MARGIN_CELLS);
        if (index == 30.0) return vec2(FOOD_EDGE_MARGIN_CELLS, board.y - 1.0 - FOOD_EDGE_MARGIN_CELLS);
        return board - vec2(1.0 + FOOD_EDGE_MARGIN_CELLS);
    }
    float candidateSeed = seed + index * 17.13;
    vec2 minimum = vec2(FOOD_EDGE_MARGIN_CELLS);
    vec2 span = max(board - minimum * 2.0, vec2(1.0));
    return clamp(
        floor(vec2(
            snake_hash(candidateSeed + 1.7) * span.x,
            snake_hash(candidateSeed + 8.9) * span.y
        )) + minimum,
        minimum,
        board - vec2(1.0)
    );
}

vec2 snake_food_target(
    float seed,
    vec2 board,
    vec2 body1,
    vec2 body2,
    vec2 body3,
    vec2 body4,
    vec2 body5
) {
    for (int i = 0; i < 32; ++i) {
        vec2 candidate = snake_food_candidate(seed, float(i), board);
        bool occupied = snake_same(candidate, body1)
            || snake_same(candidate, body2)
            || snake_same(candidate, body3)
            || snake_same(candidate, body4)
            || snake_same(candidate, body5);
        if (!occupied) return candidate;
    }
    return vec2(0.0);
}

vec2 snake_next_direction(
    vec2 head,
    vec2 target,
    vec2 previousDirection,
    vec2 board,
    vec2 body2,
    vec2 body3,
    vec2 body4,
    vec2 body5,
    float stepId
) {
    bool atTarget = snake_same(head, target);
    if (atTarget && RESPAWN_ON_CURSOR_HIT) return vec2(0.0);

    vec2 directions[4];
    directions[0] = vec2(1.0, 0.0);
    directions[1] = vec2(-1.0, 0.0);
    directions[2] = vec2(0.0, 1.0);
    directions[3] = vec2(0.0, -1.0);

    // Occasionally choose from every legal cardinal move. The seed is tied
    // to the simulation step and current head, never to the pointer, so a
    // cursor move cannot perturb the grid before the next step.
    int validCount = 0;
    for (int i = 0; i < 4; ++i) {
        vec2 direction = directions[i];
        if (snake_same(direction, -previousDirection)) continue;
        vec2 next = head + direction;
        if (snake_inside(next, board) && !snake_body_contains(next, body2, body3, body4, body5)) {
            validCount++;
        }
    }

    float moveSeed = stepId * 17.0 + head.x * 1.37 + head.y * 2.41;
    if (validCount > 0 && (atTarget || snake_hash(moveSeed) < RANDOM_MOVE_CHANCE)) {
        int randomIndex = int(floor(snake_hash(moveSeed + 91.0) * float(validCount)));
        int seen = 0;
        for (int i = 0; i < 4; ++i) {
            vec2 direction = directions[i];
            if (snake_same(direction, -previousDirection)) continue;
            vec2 next = head + direction;
            if (snake_inside(next, board) && !snake_body_contains(next, body2, body3, body4, body5)) {
                if (seen == randomIndex) return direction;
                seen++;
            }
        }
    }

    if (atTarget) return vec2(0.0);

    vec2 route = target - head;
    vec2 horizontal = route.x >= 0.0 ? vec2(1.0, 0.0) : vec2(-1.0, 0.0);
    vec2 vertical = route.y >= 0.0 ? vec2(0.0, 1.0) : vec2(0.0, -1.0);
    vec2 candidates[4];

    if (abs(route.x) >= abs(route.y)) {
        candidates[0] = horizontal;
        candidates[1] = vertical;
    } else {
        candidates[0] = vertical;
        candidates[1] = horizontal;
    }
    candidates[2] = -candidates[1];
    candidates[3] = -candidates[0];

    for (int i = 0; i < 4; ++i) {
        vec2 direction = candidates[i];
        if (snake_same(direction, -previousDirection)) continue;
        vec2 next = head + direction;
        if (snake_inside(next, board) && !snake_body_contains(next, body2, body3, body4, body5)) {
            return direction;
        }
    }
    return vec2(0.0);
}

vec2 snake_spawn_direction(float seed, vec2 board) {
    if (snake_hash(seed + 90.0) < 0.5 && board.x >= 5.0) return vec2(1.0, 0.0);
    return vec2(0.0, 1.0);
}

vec2 snake_spawn_head(float seed, vec2 board, vec2 direction) {
    float x = floor(snake_hash(seed + 1.17) * board.x);
    float y = floor(snake_hash(seed + 8.43) * board.y);
    if (direction.x > 0.5) x = 4.0 + floor(snake_hash(seed + 12.0) * max(board.x - 4.0, 1.0));
    if (direction.y > 0.5) y = 4.0 + floor(snake_hash(seed + 18.0) * max(board.y - 4.0, 1.0));
    return clamp(vec2(x, y), vec2(0.0), board - vec2(1.0));
}

bool snake_spawn_segment(vec2 cell, vec2 head, vec2 direction, float segment) {
    return snake_same(cell, head - direction * (segment - 1.0));
}

vec4 snake_paint(vec4 source, vec2 pixel, vec2 cell, float segment, float phaseCode) {
    vec2 centre = (cell + vec2(0.5)) * CELL_SIZE;
    vec2 q = abs(pixel - centre) - vec2(CELL_SIZE * 0.5);
    float distanceToCell = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0);
    float coverage = 1.0 - smoothstep(-1.0, 1.25, distanceToCell);
    vec3 colour = segment == 1.0 ? snake_head_colour(phaseCode) : snake_body_colour(segment);
    return vec4(mix(source.rgb, colour, coverage), source.a);
}

vec4 snake_paint_food(vec4 source, vec2 pixel, vec2 cell) {
    vec2 centre = (cell + vec2(0.5)) * CELL_SIZE;
    vec2 q = abs(pixel - centre) - vec2(CELL_SIZE * 0.5);
    float distanceToCell = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0);
    float coverage = 1.0 - smoothstep(-1.0, 1.25, distanceToCell);
    return vec4(mix(source.rgb, vec3(1.0, 0.04, 0.02), coverage), source.a);
}

vec4 cursor(vec2 uv) {
    vec4 source = umbriel_sample(uv);
    vec2 size = umbriel_size;
    vec2 pixel = uv * size;
    vec2 board = max(floor(size / CELL_SIZE), vec2(1.0));
    vec2 cell = clamp(floor(pixel / CELL_SIZE), vec2(0.0), board - vec2(1.0));
    vec2 cursorTarget = clamp(floor(umbriel_pointer * board), vec2(0.0), board - vec2(1.0));

    float stepId = floor(umbriel_time / STEP_SECONDS);
    float phaseCode = mod(stepId, MARKER_PHASES);
    vec4 previousMarker = umbriel_sample_previous(vec2(0.5) / size);
    float previousCode = snake_marker_phase(previousMarker);
    bool markerPixel = pixel.x < 1.0 && pixel.y < 1.0;
    bool sourceMarker = snake_marker_signature(umbriel_sample(vec2(0.5) / size));
    bool suppressDuplicate = sourceMarker;

    vec2 previousCells[5];
    vec2 sourceCells[5];
    bool previousStateValid = snake_marker_state_valid(previousMarker);
    for (int segment = 1; segment <= 5; ++segment) {
        vec4 state = umbriel_sample_previous(snake_body_state_uv(float(segment), size));
        if (!snake_body_state_valid(state, float(segment))) previousStateValid = false;
        previousCells[segment - 1] = snake_decode_body_state(state, board);
    }
    bool hasPreviousState = previousCode >= 0.0 && previousStateValid;

    // A second in-place cursor pass sees the first pass's marker and state
    // registers in its incoming texture. Adopt those saved coordinates and
    // leave that first pass untouched instead of advancing a second snake.
    bool sourceStateValid = sourceMarker;
    if (sourceMarker) {
        for (int segment = 1; segment <= 5; ++segment) {
            vec4 state = umbriel_sample(snake_body_state_uv(float(segment), size));
            if (!snake_body_state_valid(state, float(segment))) sourceStateValid = false;
            sourceCells[segment - 1] = snake_decode_body_state(state, board);
        }
        if (sourceStateValid) {
            for (int segment = 0; segment < 5; ++segment) previousCells[segment] = sourceCells[segment];
            hasPreviousState = true;
            previousCode = phaseCode;
        }
    }
    bool advance = !hasPreviousState || abs(previousCode - phaseCode) > 0.5;

    float previousIdleSteps = 0.0;
    bool previousFoodActive = false;
    vec2 previousFoodTarget = vec2(0.0);
    if (hasPreviousState) {
        vec4 previousIdleState = umbriel_sample_previous(vec2(1.5, 0.5) / size);
        previousIdleSteps = snake_decode_idle(previousIdleState.b);

        vec4 previousFoodState = umbriel_sample_previous(vec2(2.5, 0.5) / size);
        previousFoodActive = previousFoodState.b > 0.5;
        previousFoodTarget = snake_decode_state_cell(previousFoodState.rg, board);
    }

    bool pointerMoving = snake_pointer_moving();
    float idleSteps = pointerMoving ? 0.0 : previousIdleSteps;
    if (advance && !pointerMoving) idleSteps = min(previousIdleSteps + 1.0, IDLE_STEP_LIMIT);

    bool foodActive = !pointerMoving && previousFoodActive;
    vec2 foodTarget = previousFoodTarget;
    if (!foodActive && !pointerMoving && idleSteps >= IDLE_STEP_LIMIT) {
        foodActive = true;
        foodTarget = snake_food_target(
            stepId + 313.0,
            board,
            previousCells[0],
            previousCells[1],
            previousCells[2],
            previousCells[3],
            previousCells[4]
        );
    }
    if (foodActive && advance && hasPreviousState && snake_same(previousCells[0], foodTarget)) {
        foodTarget = snake_food_target(
            stepId + 977.0,
            board,
            previousCells[0],
            previousCells[1],
            previousCells[2],
            previousCells[3],
            previousCells[4]
        );
    }
    vec2 chaseTarget = foodActive ? foodTarget : cursorTarget;
    bool cursorReached = !foodActive && hasPreviousState && snake_same(previousCells[0], cursorTarget);

    vec2 currentCells[5];
    bool currentStateValid = false;
    if (suppressDuplicate && sourceStateValid) {
        for (int segment = 0; segment < 5; ++segment) currentCells[segment] = sourceCells[segment];
        currentStateValid = true;
    } else if (suppressDuplicate && hasPreviousState) {
        for (int segment = 0; segment < 5; ++segment) currentCells[segment] = previousCells[segment];
        currentStateValid = true;
    } else if (!hasPreviousState || (RESPAWN_ON_CURSOR_HIT && cursorReached)) {
        vec2 spawnDirection = snake_spawn_direction(stepId, board);
        vec2 spawnHead = snake_spawn_head(stepId, board, spawnDirection);
        currentCells[0] = spawnHead;
        currentCells[1] = spawnHead - spawnDirection;
        currentCells[2] = spawnHead - spawnDirection * 2.0;
        currentCells[3] = spawnHead - spawnDirection * 3.0;
        currentCells[4] = spawnHead - spawnDirection * 4.0;
        currentStateValid = true;
    } else if (!advance) {
        for (int segment = 0; segment < 5; ++segment) currentCells[segment] = previousCells[segment];
        currentStateValid = true;
    } else {
        vec2 previousDirection = snake_previous_direction(previousCells[0], previousCells[1]);
        vec2 nextDirection = snake_next_direction(
            previousCells[0],
            chaseTarget,
            previousDirection,
            board,
            previousCells[1],
            previousCells[2],
            previousCells[3],
            previousCells[4],
            stepId
        );
        currentCells[0] = previousCells[0] + nextDirection;
        currentCells[1] = previousCells[0];
        currentCells[2] = previousCells[1];
        currentCells[3] = previousCells[2];
        currentCells[4] = previousCells[3];
        currentStateValid = true;
    }

    vec4 result = source;
    if (!suppressDuplicate && currentStateValid) {
        if (foodActive && snake_same(cell, foodTarget)) {
            result = snake_paint_food(result, pixel, cell);
        }
        for (int segment = 1; segment <= 5; ++segment) {
            if (snake_same(cell, currentCells[segment - 1])) {
                result = snake_paint(result, pixel, cell, float(segment), phaseCode);
                break;
            }
        }
    }

    // Keep the one-pixel step sentinel out of the logical grid and out of the
    // green snake. It is overwritten every frame, so the next frame can tell
    // whether the current 100 ms step has already been applied.
    if (markerPixel) result = snake_marker_colour(phaseCode, currentStateValid);
    if (pixel.x >= 1.0 && pixel.x < 2.0 && pixel.y < 1.0) {
        result = snake_idle_state_colour(idleSteps);
    }
    if (pixel.x >= 2.0 && pixel.x < 3.0 && pixel.y < 1.0) {
        result = snake_food_state_colour(foodActive, foodTarget, board);
    }
    for (int segment = 1; segment <= 5; ++segment) {
        if (pixel.x >= 2.0 + float(segment) && pixel.x < 3.0 + float(segment) && pixel.y < 1.0) {
            if (currentStateValid) {
                result = snake_body_state_colour(currentCells[segment - 1], float(segment), board);
            } else {
                result = vec4(0.0, 0.0, 0.0, 1.0);
            }
        }
    }
    return result;
}
