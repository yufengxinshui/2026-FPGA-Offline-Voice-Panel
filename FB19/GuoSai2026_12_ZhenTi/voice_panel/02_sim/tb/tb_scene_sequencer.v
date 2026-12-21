`timescale 1ns / 1ps
// ============================================================================
// testbench : tb_scene_sequencer
// 验证对象 : scene_sequencer
// 覆盖     : 0/200/400ms 时序、三场景参数、锁定跳过不压缩栅格、
//            抢占、忙时重开、start_force_all、step 单周期、mute_target
// 自检     : 末尾输出 SELFCHECK: PASS/FAIL, checks=N, fails=M
// ============================================================================

module tb_scene_sequencer;

    localparam integer CLK_HZ = 100_000;

    reg clk;
    reg rst_n;
    reg start;
    reg start_force_all;
    reg [1:0] scene_id;
    reg preempt;
    reg [3:0] lock_status;

    wire busy;
    wire done;
    wire step_valid;
    wire [1:0] step_obj;
    wire [1:0] step_val;
    wire mute_target;

    wire tick_1ms;

    tick_gen #(
        .CLK_HZ (CLK_HZ)
    ) u_tick (
        .clk      (clk),
        .rst_n    (rst_n),
        .tick_1ms (tick_1ms),
        .tick_1s  ()
    );

    scene_sequencer #(
        .FAN_DELAY_MS    (200),
        .SOCKET_DELAY_MS (400)
    ) dut (
        .clk             (clk),
        .rst_n           (rst_n),
        .tick_1ms        (tick_1ms),
        .start           (start),
        .start_force_all (start_force_all),
        .scene_id        (scene_id),
        .preempt         (preempt),
        .lock_status     (lock_status),
        .busy            (busy),
        .done            (done),
        .step_valid      (step_valid),
        .step_obj        (step_obj),
        .step_val        (step_val),
        .mute_target     (mute_target)
    );

    integer checks;
    integer fails;
    integer ms_now;
    integer t0_ms;
    integer light_cnt, fan_cnt, socket_cnt, done_cnt;
    integer light_ms, fan_ms, socket_ms, done_ms;
    reg [1:0] light_val_cap, fan_val_cap, socket_val_cap;
    integer width_err;
    reg step_d;

    initial begin
        checks = 0;
        fails  = 0;
        ms_now = 0;
        t0_ms  = 0;
        light_cnt = 0; fan_cnt = 0; socket_cnt = 0; done_cnt = 0;
        light_ms = 0; fan_ms = 0; socket_ms = 0; done_ms = 0;
        light_val_cap = 2'd0; fan_val_cap = 2'd0; socket_val_cap = 2'd0;
        width_err = 0;
        step_d = 1'b0;
    end

    always @(negedge clk) begin
        if (tick_1ms) ms_now = ms_now + 1;

        if (step_valid && step_d) width_err = width_err + 1;
        step_d = step_valid;

        if (step_valid) begin
            case (step_obj)
                2'd0: begin light_cnt = light_cnt + 1; light_ms = ms_now; light_val_cap = step_val; end
                2'd1: begin fan_cnt   = fan_cnt   + 1; fan_ms   = ms_now; fan_val_cap   = step_val; end
                2'd2: begin socket_cnt= socket_cnt+ 1; socket_ms= ms_now; socket_val_cap= step_val; end
                default: ;
            endcase
        end
        if (done) begin
            done_cnt = done_cnt + 1;
            done_ms  = ms_now;
        end
    end

    task check;
        input cond;
        input integer id;
        begin
            checks = checks + 1;
            if (!cond) begin
                fails = fails + 1;
                $display("FAIL[%0d] t=%0t", id, $time);
            end else begin
                $display("PASS[%0d] t=%0t", id, $time);
            end
        end
    endtask

    task wait_ms;
        input integer n;
        integer i;
        begin
            for (i = 0; i < n * (CLK_HZ / 1000); i = i + 1) begin
                @(negedge clk);
            end
        end
    endtask

    task clear_stats;
        begin
            light_cnt = 0; fan_cnt = 0; socket_cnt = 0; done_cnt = 0;
            light_ms = 0; fan_ms = 0; socket_ms = 0; done_ms = 0;
            light_val_cap = 2'd0; fan_val_cap = 2'd0; socket_val_cap = 2'd0;
            width_err = 0;
        end
    endtask

    task start_scene;
        input [1:0] id;
        input       force_all;
        input [3:0] locks;
        begin
            @(negedge clk);
            scene_id        = id;
            start_force_all = force_all;
            lock_status     = locks;
            start           = 1'b1;
            t0_ms           = ms_now;
            @(negedge clk);
            start           = 1'b0;
            @(negedge clk);
            @(negedge clk);
        end
    endtask

    task preempt_now;
        begin
            @(negedge clk);
            preempt = 1'b1;
            @(negedge clk);
            preempt = 1'b0;
            @(negedge clk);
        end
    endtask

    initial clk = 1'b0;
    always #5000 clk = ~clk;

    initial begin
        rst_n = 1'b0;
        start = 1'b0;
        start_force_all = 1'b0;
        scene_id = 2'd0;
        preempt = 1'b0;
        lock_status = 4'd0;

        repeat (10) @(negedge clk);
        rst_n = 1'b1;
        wait_ms(2);

        // ------------------------------------------------------------------
        // T1 复位
        // ------------------------------------------------------------------
        check(busy == 1'b0, 1);
        check(done == 1'b0, 2);
        check(step_valid == 1'b0, 3);
        check(mute_target == 1'b0, 4);       // scene_id=0

        // ------------------------------------------------------------------
        // T2 场景 0 时序
        // ------------------------------------------------------------------
        clear_stats;
        start_scene(2'd0, 1'b0, 4'b0000);
        check(busy == 1'b1, 5);
        check(light_cnt == 1, 6);
        check(light_val_cap == 2'd1, 7);
        check((light_ms - t0_ms) <= 1, 8);
        wait_ms(205);
        check(fan_cnt == 1, 9);
        check(fan_val_cap == 2'd1, 10);
        check((fan_ms - t0_ms) >= 199 && (fan_ms - t0_ms) <= 201, 11);
        wait_ms(200);
        check(socket_cnt == 1, 12);
        check(socket_val_cap == 2'd0, 13);
        check((socket_ms - t0_ms) >= 399 && (socket_ms - t0_ms) <= 401, 14);
        check(done_cnt == 1, 15);
        check((done_ms - t0_ms) >= 399 && (done_ms - t0_ms) <= 401, 16);
        check(busy == 1'b0, 17);
        check(width_err == 0, 18);
        check(mute_target == 1'b0, 19);

        // ------------------------------------------------------------------
        // T3 场景 1 / 2 参数
        // ------------------------------------------------------------------
        clear_stats;
        start_scene(2'd1, 1'b0, 4'b0000);
        check(light_val_cap == 2'd0, 20);
        check(mute_target == 1'b1, 21);
        wait_ms(205);
        check(fan_val_cap == 2'd1, 22);
        wait_ms(200);
        check(socket_val_cap == 2'd0, 23);

        clear_stats;
        start_scene(2'd2, 1'b0, 4'b0000);
        check(light_val_cap == 2'd0, 24);
        check(mute_target == 1'b1, 25);
        wait_ms(205);
        check(fan_val_cap == 2'd0, 26);
        wait_ms(200);
        check(done_cnt == 1, 27);

        // ------------------------------------------------------------------
        // T4 锁定对象跳过、栅格不压缩
        // ------------------------------------------------------------------
        clear_stats;
        start_scene(2'd0, 1'b0, 4'b0010);    // 风扇锁定
        check(light_cnt == 1, 28);
        wait_ms(205);
        check(fan_cnt == 0, 29);
        wait_ms(200);
        check(socket_cnt == 1, 30);
        check((socket_ms - t0_ms) >= 399 && (socket_ms - t0_ms) <= 401, 31);
        check(done_cnt == 1, 32);

        clear_stats;
        start_scene(2'd0, 1'b0, 4'b0001);    // 灯锁定
        check(light_cnt == 0, 33);
        wait_ms(205);
        check(fan_cnt == 1, 34);
        check((fan_ms - t0_ms) >= 199 && (fan_ms - t0_ms) <= 201, 35);
        wait_ms(200);
        check(socket_cnt == 1, 36);

        clear_stats;
        start_scene(2'd0, 1'b0, 4'b0111);    // 三设备全锁
        check(light_cnt == 0 && fan_cnt == 0 && socket_cnt == 0, 37);
        wait_ms(405);
        check(done_cnt == 1, 38);
        check((done_ms - t0_ms) >= 399 && (done_ms - t0_ms) <= 401, 39);

        // ------------------------------------------------------------------
        // T5 抢占：只保留已执行步骤，不再 done
        // ------------------------------------------------------------------
        clear_stats;
        start_scene(2'd0, 1'b0, 4'b0000);
        check(light_cnt == 1, 40);
        wait_ms(100);
        preempt_now;
        check(busy == 1'b0, 41);
        wait_ms(350);
        check(fan_cnt == 0, 42);
        check(socket_cnt == 0, 43);
        check(done_cnt == 0, 44);

        // ------------------------------------------------------------------
        // T6 忙时重开：新场景从 T0 重新计时
        // ------------------------------------------------------------------
        clear_stats;
        start_scene(2'd0, 1'b0, 4'b0000);
        check(light_val_cap == 2'd1, 45);
        wait_ms(100);
        start_scene(2'd2, 1'b0, 4'b0000);    // 重开为离家
        check(light_cnt == 2, 46);           // 旧场景 1 次 + 新场景 1 次
        check(light_val_cap == 2'd0, 47);
        check(busy == 1'b1, 48);
        wait_ms(205);
        check(fan_cnt == 1, 49);
        check(fan_val_cap == 2'd0, 50);
        check((fan_ms - t0_ms) >= 199 && (fan_ms - t0_ms) <= 201, 51);
        wait_ms(200);
        check(socket_cnt == 1, 52);
        check(done_cnt == 1, 53);

        // ------------------------------------------------------------------
        // T7 start_force_all：忽略既有锁
        // ------------------------------------------------------------------
        clear_stats;
        start_scene(2'd0, 1'b1, 4'b1111);
        check(light_cnt == 1, 54);
        check(light_val_cap == 2'd1, 55);
        wait_ms(205);
        check(fan_cnt == 1, 56);
        check(fan_val_cap == 2'd1, 57);
        wait_ms(200);
        check(socket_cnt == 1, 58);
        check(done_cnt == 1, 59);

        if (fails == 0) begin
            $display("SELFCHECK: PASS, checks=%0d, fails=0", checks);
        end else begin
            $display("SELFCHECK: FAIL, checks=%0d, fails=%0d", checks, fails);
        end
        $finish;
    end

    initial begin
        repeat (20000) #1_000_000;   // 20s 超时
        $display("SELFCHECK: FAIL, checks=%0d, fails=%0d, GLOBAL_TIMEOUT", checks, fails);
        $finish;
    end

endmodule
