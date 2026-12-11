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
const int DEFAULT_SEGMENTS = 5;
const int MAX_SEGMENTS = 20;
const float STATE_MARGIN_CELLS = 20.0;
const float LIFE_TAG_BASE = 0.15;
const float LIFE_TAG_STEP = 0.30;
const int LIFE_NORMAL = 0;
const int LIFE_EXITING = 1;
const int LIFE_WAITING = 2;
const float EXIT_DELAY_STEPS = 30.0;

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
    // Every body segment uses the same green shade; only the head is darker.
    return vec3(0.12, 0.78, 0.16);
}

vec3 snake_head_colour(float phaseCode) {
    // A dark green head with a tiny blue code for the simulation step.
    return vec3(0.02, 0.32, 0.05)
        + vec3(0.0, 0.0, 0.015 + phaseCode * 0.004);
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
    // x=3..12 on the first row; each register stores two segments as RGBA.
    return (vec2(2.5 + segment, 0.5)) / size;
}

vec2 snake_encode_body_cell(vec2 cell, bool valid, vec2 board) {
    if (!valid) return vec2(0.0);
    vec2 stateBoard = board + vec2(2.0 * STATE_MARGIN_CELLS);
    return (cell + vec2(STATE_MARGIN_CELLS + 0.5)) / stateBoard;
}

vec4 snake_body_state_colour(
    vec2 firstCell,
    bool firstValid,
    vec2 secondCell,
    bool secondValid,
    vec2 board
) {
    return vec4(
        snake_encode_body_cell(firstCell, firstValid, board),
        snake_encode_body_cell(secondCell, secondValid, board)
    );
}

vec4 snake_body_state_empty() {
    return vec4(0.0, 0.0, 0.0, 1.0);
}

bool snake_body_state_valid(vec4 state, bool second) {
    vec2 encoded = second ? state.ba : state.rg;
    return encoded.x > 0.001 && encoded.y > 0.001;
}

vec2 snake_decode_body_state(vec4 state, vec2 board) {
    vec2 stateBoard = board + vec2(2.0 * STATE_MARGIN_CELLS);
    return clamp(
        floor(state.rg * stateBoard - vec2(STATE_MARGIN_CELLS)),
        vec2(-STATE_MARGIN_CELLS),
        board - vec2(1.0) + vec2(STATE_MARGIN_CELLS)
    );
}

vec2 snake_decode_body_pair(vec4 state, bool second, vec2 board) {
    vec2 stateBoard = board + vec2(2.0 * STATE_MARGIN_CELLS);
    vec2 encoded = second ? state.ba : state.rg;
    return clamp(
        floor(encoded * stateBoard - vec2(STATE_MARGIN_CELLS)),
        vec2(-STATE_MARGIN_CELLS),
        board - vec2(1.0) + vec2(STATE_MARGIN_CELLS)
    );
}

vec2 snake_life_state_uv(vec2 size) {
    return vec2(13.5, 0.5) / size;
}

float snake_direction_code(vec2 direction) {
    if (direction.x > 0.5) return 0.15;
    if (direction.x < -0.5) return 0.35;
    if (direction.y > 0.5) return 0.55;
    return 0.75;
}

vec2 snake_decode_direction(float code) {
    if (code < 0.25) return vec2(1.0, 0.0);
    if (code < 0.45) return vec2(-1.0, 0.0);
    if (code < 0.65) return vec2(0.0, 1.0);
    return vec2(0.0, -1.0);
}

vec4 snake_life_state_colour(int mode, float timer, vec2 direction) {
    return vec4(
        LIFE_TAG_BASE + float(mode) * LIFE_TAG_STEP,
        clamp((timer + 0.5) / (EXIT_DELAY_STEPS + 1.0), 0.0, 1.0),
        snake_direction_code(direction),
        1.0
    );
}

bool snake_life_state_valid(vec4 state) {
    return state.r >= LIFE_TAG_BASE - 0.08
        && state.r <= LIFE_TAG_BASE + 2.0 * LIFE_TAG_STEP + 0.08
        && state.b >= 0.10
        && state.b <= 0.85;
}

int snake_decode_life_mode(vec4 state) {
    return int(clamp(floor((state.r - LIFE_TAG_BASE) / LIFE_TAG_STEP + 0.5), 0.0, 2.0));
}

float snake_decode_life_timer(vec4 state) {
    return clamp(floor(state.g * (EXIT_DELAY_STEPS + 1.0)), 0.0, EXIT_DELAY_STEPS);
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

bool snake_body_contains(vec2 cell, vec2 cells[20], int length) {
    for (int segment = 1; segment < MAX_SEGMENTS; ++segment) {
        if (segment < length && snake_same(cell, cells[segment])) return true;
    }
    return false;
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
    vec2 cells[20],
    int length
) {
    for (int i = 0; i < 32; ++i) {
        vec2 candidate = snake_food_candidate(seed, float(i), board);
        bool occupied = false;
        for (int segment = 0; segment < MAX_SEGMENTS; ++segment) {
            if (segment < length && snake_same(candidate, cells[segment])) occupied = true;
        }
        if (!occupied) return candidate;
    }
    return vec2(0.0);
}

vec2 snake_next_direction(
    vec2 head,
    vec2 target,
    vec2 previousDirection,
    vec2 board,
    vec2 cells[20],
    int length,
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
        if (snake_inside(next, board) && !snake_body_contains(next, cells, length)) {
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
            if (snake_inside(next, board) && !snake_body_contains(next, cells, length)) {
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
        if (snake_inside(next, board) && !snake_body_contains(next, cells, length)) {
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
    if (direction.x < -0.5) x = floor(snake_hash(seed + 13.0) * max(board.x - 4.0, 1.0));
    if (direction.y > 0.5) y = 4.0 + floor(snake_hash(seed + 18.0) * max(board.y - 4.0, 1.0));
    if (direction.y < -0.5) y = floor(snake_hash(seed + 19.0) * max(board.y - 4.0, 1.0));
    return clamp(vec2(x, y), vec2(0.0), board - vec2(1.0));
}

vec2 snake_spawn_edge_direction(float seed) {
    float side = floor(snake_hash(seed + 501.0) * 4.0);
    if (side < 1.0) return vec2(1.0, 0.0);
    if (side < 2.0) return vec2(-1.0, 0.0);
    if (side < 3.0) return vec2(0.0, 1.0);
    return vec2(0.0, -1.0);
}

vec2 snake_spawn_edge_head(float seed, vec2 board, vec2 direction) {
    float x = floor(snake_hash(seed + 511.0) * board.x);
    float y = floor(snake_hash(seed + 519.0) * board.y);
    if (direction.x > 0.5) x = 0.0;
    if (direction.x < -0.5) x = board.x - 1.0;
    if (direction.y > 0.5) y = 0.0;
    if (direction.y < -0.5) y = board.y - 1.0;
    return clamp(vec2(x, y), vec2(0.0), board - vec2(1.0));
}

vec2 snake_exit_direction(
    vec2 head,
    vec2 previousDirection,
    vec2 board,
    vec2 cells[20],
    int length
) {
    vec2 directions[4];
    directions[0] = vec2(1.0, 0.0);
    directions[1] = vec2(-1.0, 0.0);
    directions[2] = vec2(0.0, 1.0);
    directions[3] = vec2(0.0, -1.0);
    float bestDistance = 1000000.0;
    vec2 bestDirection = previousDirection;
    for (int i = 0; i < 4; ++i) {
        if (snake_same(directions[i], -previousDirection)) continue;
        vec2 next = head + directions[i];
        if (snake_inside(next, board) && snake_body_contains(next, cells, length)) continue;
        float distanceToSide = directions[i].x > 0.5
            ? board.x - 1.0 - head.x
            : directions[i].x < -0.5
                ? head.x
                : directions[i].y > 0.5
                    ? board.y - 1.0 - head.y
                    : head.y;
        if (distanceToSide < bestDistance) {
            bestDistance = distanceToSide;
            bestDirection = directions[i];
        }
    }
    return bestDistance < 1000000.0 ? bestDirection : previousDirection;
}

bool snake_all_outside(vec2 cells[20], int length, vec2 board) {
    for (int segment = 0; segment < MAX_SEGMENTS; ++segment) {
        if (segment < length && snake_inside(cells[segment], board)) return false;
    }
    return true;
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

    vec2 previousCells[MAX_SEGMENTS];
    vec2 sourceCells[MAX_SEGMENTS];
    vec2 currentCells[MAX_SEGMENTS];
    for (int segment = 0; segment < MAX_SEGMENTS; ++segment) {
        previousCells[segment] = vec2(0.0);
        sourceCells[segment] = vec2(0.0);
        currentCells[segment] = vec2(0.0);
    }

    vec4 previousLife = umbriel_sample_previous(snake_life_state_uv(size));
    bool previousLifeValid = snake_life_state_valid(previousLife);
    int previousMode = previousLifeValid ? snake_decode_life_mode(previousLife) : LIFE_NORMAL;
    float previousTimer = previousLifeValid ? snake_decode_life_timer(previousLife) : 0.0;
    vec2 previousDirection = previousLifeValid ? snake_decode_direction(previousLife.b) : vec2(1.0, 0.0);
    bool previousBodyValid = true;
    bool previousBodyGap = false;
    int previousLength = 0;
    for (int pair = 0; pair < MAX_SEGMENTS / 2; ++pair) {
        vec4 state = umbriel_sample_previous(snake_body_state_uv(float(pair + 1), size));
        bool firstValid = snake_body_state_valid(state, false);
        bool secondValid = snake_body_state_valid(state, true);
        if (firstValid && !previousBodyGap) {
            previousCells[2 * pair] = snake_decode_body_pair(state, false, board);
            previousLength++;
        } else if (firstValid) {
            previousBodyValid = false;
        } else {
            previousBodyGap = true;
        }
        if (secondValid && !previousBodyGap) {
            previousCells[2 * pair + 1] = snake_decode_body_pair(state, true, board);
            previousLength++;
        } else if (secondValid) {
            previousBodyValid = false;
        } else {
            previousBodyGap = true;
        }
    }
    bool previousShapeValid = previousCode >= 0.0
        && snake_marker_state_valid(previousMarker)
        && previousLifeValid
        && previousBodyValid
        && ((previousMode == LIFE_WAITING && previousLength == 0)
            || (previousMode != LIFE_WAITING && previousLength >= DEFAULT_SEGMENTS));

    // A second in-place cursor pass sees the first pass's marker and state
    // registers in its incoming texture. Adopt those saved coordinates and
    // leave that first pass untouched instead of advancing a second snake.
    bool sourceStateValid = sourceMarker;
    int sourceMode = LIFE_NORMAL;
    float sourceTimer = 0.0;
    vec2 sourceDirection = vec2(1.0, 0.0);
    int sourceLength = 0;
    if (sourceMarker) {
        vec4 life = umbriel_sample(snake_life_state_uv(size));
        sourceStateValid = snake_life_state_valid(life);
        sourceMode = sourceStateValid ? snake_decode_life_mode(life) : LIFE_NORMAL;
        sourceTimer = sourceStateValid ? snake_decode_life_timer(life) : 0.0;
        sourceDirection = sourceStateValid ? snake_decode_direction(life.b) : vec2(1.0, 0.0);
        bool sourceBodyGap = false;
        bool sourceBodyValid = true;
        for (int pair = 0; pair < MAX_SEGMENTS / 2; ++pair) {
            vec4 state = umbriel_sample(snake_body_state_uv(float(pair + 1), size));
            bool firstValid = snake_body_state_valid(state, false);
            bool secondValid = snake_body_state_valid(state, true);
            if (firstValid && !sourceBodyGap) {
                sourceCells[2 * pair] = snake_decode_body_pair(state, false, board);
                sourceLength++;
            } else if (firstValid) {
                sourceBodyValid = false;
            } else {
                sourceBodyGap = true;
            }
            if (secondValid && !sourceBodyGap) {
                sourceCells[2 * pair + 1] = snake_decode_body_pair(state, true, board);
                sourceLength++;
            } else if (secondValid) {
                sourceBodyValid = false;
            } else {
                sourceBodyGap = true;
            }
        }
        sourceStateValid = sourceStateValid
            && sourceBodyValid
            && ((sourceMode == LIFE_WAITING && sourceLength == 0)
                || (sourceMode != LIFE_WAITING && sourceLength >= DEFAULT_SEGMENTS));
        if (sourceStateValid) {
            for (int segment = 0; segment < MAX_SEGMENTS; ++segment) previousCells[segment] = sourceCells[segment];
            previousLength = sourceLength;
            previousMode = sourceMode;
            previousTimer = sourceTimer;
            previousDirection = sourceDirection;
            previousShapeValid = true;
            previousCode = phaseCode;
        }
    }
    bool hasPreviousState = previousShapeValid;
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
    // Idle state belongs to the cursor, not to the snake lifecycle. Preserve
    // it while the body is exiting or waiting; only actual pointer motion
    // resets the counter and food mode.
    float idleSteps = pointerMoving ? 0.0 : previousIdleSteps;
    if (advance && !pointerMoving && previousMode == LIFE_NORMAL) {
        idleSteps = min(previousIdleSteps + 1.0, IDLE_STEP_LIMIT);
    }

    bool foodActive = !pointerMoving && previousFoodActive;
    vec2 foodTarget = previousFoodTarget;
    // Do not create or move food while the snake is exiting or waiting. If a
    // food target already exists, the state above carries it unchanged through
    // the lifecycle; otherwise the first normal on-screen frame creates it.
    if (!foodActive
        && !pointerMoving
        && previousMode == LIFE_NORMAL
        && idleSteps >= IDLE_STEP_LIMIT) {
        foodActive = true;
        foodTarget = snake_food_target(stepId + 313.0, board, previousCells, previousLength);
    }
    bool eatingFood = foodActive
        && advance
        && hasPreviousState
        && previousMode == LIFE_NORMAL
        && previousLength > 0
        && snake_same(previousCells[0], foodTarget);
    if (eatingFood) {
        foodTarget = snake_food_target(stepId + 977.0, board, previousCells, previousLength);
    }
    vec2 chaseTarget = foodActive ? foodTarget : cursorTarget;
    bool cursorReached = !foodActive
        && hasPreviousState
        && previousMode == LIFE_NORMAL
        && snake_same(previousCells[0], cursorTarget);

    int currentLength = 0;
    int currentMode = previousMode;
    float currentTimer = previousTimer;
    vec2 currentDirection = previousDirection;
    bool currentStateValid = false;
    if (suppressDuplicate && sourceStateValid) {
        for (int segment = 0; segment < MAX_SEGMENTS; ++segment) currentCells[segment] = sourceCells[segment];
        currentLength = sourceLength;
        currentMode = sourceMode;
        currentTimer = sourceTimer;
        currentDirection = sourceDirection;
        currentStateValid = true;
    } else if (suppressDuplicate && hasPreviousState) {
        for (int segment = 0; segment < MAX_SEGMENTS; ++segment) currentCells[segment] = previousCells[segment];
        currentLength = previousLength;
        currentMode = previousMode;
        currentTimer = previousTimer;
        currentDirection = previousDirection;
        currentStateValid = true;
    } else if (!hasPreviousState || (RESPAWN_ON_CURSOR_HIT && cursorReached)) {
        vec2 spawnDirection = snake_spawn_direction(stepId, board);
        vec2 spawnHead = snake_spawn_head(stepId, board, spawnDirection);
        currentDirection = spawnDirection;
        currentLength = DEFAULT_SEGMENTS;
        for (int segment = 0; segment < MAX_SEGMENTS; ++segment) {
            currentCells[segment] = segment < DEFAULT_SEGMENTS
                ? spawnHead - spawnDirection * float(segment)
                : vec2(0.0);
        }
        currentMode = LIFE_NORMAL;
        currentTimer = 0.0;
        currentStateValid = true;
    } else if (!advance) {
        for (int segment = 0; segment < MAX_SEGMENTS; ++segment) currentCells[segment] = previousCells[segment];
        currentLength = previousLength;
        currentMode = previousMode;
        currentTimer = previousTimer;
        currentDirection = previousDirection;
        currentStateValid = true;
    } else if (previousMode == LIFE_WAITING) {
        if (previousTimer >= EXIT_DELAY_STEPS) {
            currentDirection = snake_spawn_edge_direction(stepId);
            vec2 edgeHead = snake_spawn_edge_head(stepId, board, currentDirection);
            currentLength = DEFAULT_SEGMENTS;
            for (int segment = 0; segment < MAX_SEGMENTS; ++segment) {
                currentCells[segment] = segment < DEFAULT_SEGMENTS
                    ? edgeHead - currentDirection * float(segment)
                    : vec2(0.0);
            }
            currentMode = LIFE_NORMAL;
            currentTimer = 0.0;
        } else {
            currentLength = 0;
            currentMode = LIFE_WAITING;
            currentTimer = min(previousTimer + 1.0, EXIT_DELAY_STEPS);
        }
        currentStateValid = true;
    } else if (previousMode == LIFE_EXITING || previousLength >= MAX_SEGMENTS) {
        currentLength = MAX_SEGMENTS;
        currentMode = LIFE_EXITING;
        currentTimer = 0.0;
        currentDirection = previousMode == LIFE_EXITING
            ? previousDirection
            : snake_exit_direction(
                previousCells[0],
                snake_previous_direction(previousCells[0], previousCells[1]),
                board,
                previousCells,
                previousLength
            );
        currentCells[0] = previousCells[0] + currentDirection;
        for (int segment = 1; segment < MAX_SEGMENTS; ++segment) {
            currentCells[segment] = previousCells[segment - 1];
        }
        if (snake_all_outside(currentCells, currentLength, board)) {
            currentLength = 0;
            currentMode = LIFE_WAITING;
            currentTimer = 0.0;
            for (int segment = 0; segment < MAX_SEGMENTS; ++segment) currentCells[segment] = vec2(0.0);
        }
        currentStateValid = true;
    } else {
        int nextLength = previousLength + (eatingFood && previousLength < MAX_SEGMENTS ? 1 : 0);
        vec2 nextDirection = snake_next_direction(
            previousCells[0],
            chaseTarget,
            snake_previous_direction(previousCells[0], previousCells[1]),
            board,
            previousCells,
            previousLength,
            stepId
        );
        currentCells[0] = previousCells[0] + nextDirection;
        for (int segment = 1; segment < MAX_SEGMENTS; ++segment) {
            currentCells[segment] = segment < nextLength
                ? previousCells[segment - 1]
                : vec2(0.0);
        }
        currentLength = nextLength;
        currentMode = LIFE_NORMAL;
        currentTimer = 0.0;
        currentDirection = nextDirection;
        currentStateValid = true;
    }

    vec4 result = source;
    if (!suppressDuplicate && currentStateValid) {
        // Food belongs to the cursor idle state, so it remains visible while
        // the snake is exiting or waiting off-screen.
        if (foodActive && snake_same(cell, foodTarget)) {
            result = snake_paint_food(result, pixel, cell);
        }
        if (currentMode != LIFE_WAITING) {
            for (int segment = 0; segment < MAX_SEGMENTS; ++segment) {
                if (segment < currentLength
                    && snake_inside(currentCells[segment], board)
                    && snake_same(cell, currentCells[segment])) {
                    result = snake_paint(result, pixel, cell, float(segment + 1), phaseCode);
                    break;
                }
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
    for (int pair = 0; pair < MAX_SEGMENTS / 2; ++pair) {
        if (pixel.x >= 3.0 + float(pair) && pixel.x < 4.0 + float(pair) && pixel.y < 1.0) {
            int first = pair * 2;
            int second = first + 1;
            result = currentStateValid
                ? snake_body_state_colour(
                    currentCells[first], first < currentLength,
                    currentCells[second], second < currentLength,
                    board
                )
                : snake_body_state_empty();
        }
    }
    if (pixel.x >= 13.0 && pixel.x < 14.0 && pixel.y < 1.0) {
        result = currentStateValid
            ? snake_life_state_colour(currentMode, currentTimer, currentDirection)
            : vec4(0.0, 0.0, 0.0, 1.0);
    }
    return result;
}
