// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import "@openzeppelin/contracts/utils/Address.sol";
import "@openzeppelin/contracts/utils/math/Math.sol";

import "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/access/AccessControlUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/utils/PausableUpgradeable.sol";

contract MetaNodeStake is Initializable,UUPSUpgradeable,PausableUpgradeable,AccessControlUpgradeable{
    /**
     * AccessControlUpgradeable为可升级智能合约提供灵活且安全的权限管理的核心组件
     */

        
    using SafeERC20 for IERC20;
    using Address for address;
    using Math for uint256;


    bytes32 public constant ADMIN_ROLE = keccak256("admin_role");
    bytes32 public constant UPGRADE_ROLE = keccak256("upgrade_role");

    uint256 public constant ETH_PID = 0;


    struct Pool{
         // 质押代币的地址
        address stTokenAddress;
        //质押池的权重，影响奖励分配
        uint256 poolWeight;
        //最后一次计算奖励的区块号 ，结算收益到哪一个区块了

        uint256 lastRewardBlock;
        //每个质押代币累积 分配的RCC 数量 ，每一个质押token可以获取的代币梳理
        //质押 1个ETH经过1个区块高度，能拿到 n 个MetaNode
        uint256 accMetaNodePerST;
        //池中的总质押代币量
        uint256 stTokenAmount;
        //最小质押金额
        uint256 minDepositAmount;
        //解除质押的锁定区块数，需要等待多少个区块可以提取
        uint256 unstakeLockedBlocks;

    }

    struct UnstakeRequest {
        // 用户取消质押的代币数量，要取出多少个 token
        uint256 amount; 
        // 解质押的区块高度
        uint256 unlockBlocks; 
    }

    struct User {
        // 记录用户相对每个资金池 的质押记录

        //用户质押的代币数量
        uint256 stAmount;

        //已分配的 MetaNode数量  已经拿走的数量
        uint256 finishedMetaNode;

        //待领取的 MetaNode 数量  没有拿走的代币奖励
        uint256 pendingMetaNode;
  
        //解质押请求列表，每个请求包含解质押数量和解锁区块
        UnstakeRequest[] requests;
    }

     //资金池 id => 用户地址 => 用户信息
    mapping(uint256 => mapping(address => User)) public user; 

    // 质押开始区块高度
    uint256 public startBlock; 
    // 质押结束区块高度
    uint256 public endBlock; 
    // 每个区块高度，MetaNode 的奖励数量
    uint256 public MetaNodePerBlock; 

    // 是否暂停提现
    bool public withdrawPaused; 
    // 是否暂停领取
    bool public claimPaused; 

    // MetaNode 代币地址
    IERC20 public MetaNode; 

    // 所有资金池的权重总和
    uint256 public totalPoolWeight; 
    // 资金池列表
    Pool[] public pool; 


    event SetMetaNode(IERC20 indexed MetaNode);
    event PauseWithdraw();
    event UnpauseWithdraw();
    event PauseClaim();
    event UnpauseClaim();
    event SetStartBlock(uint256 indexed startBlock);
    event SetEndBlock(uint256 indexed endBlock);
    event SetMetaNodePerBlock(uint256 indexed MetaNodePerBlock);

     event AddPool(
        address indexed stTokenAddress,
        uint256 indexed poolWeight,
        uint256 indexed lastRewardBlock,
        uint256 minDepositAmount,
        uint256 unstakeLockedBlocks
    );

    event UpdatePoolInfo(
        uint256 indexed poolId,
        uint256 indexed minDepositAmount,
        uint256 indexed unstakeLockedBlocks
    );

    event SetPoolWeight(
        uint256 indexed poolId,
        uint256 indexed poolWeight,
        uint256 totalPoolWeight
    );

    event UpdatePool(
        uint256 indexed poolId,
        uint256 indexed lastRewardBlock,
        uint256 totalMetaNode
    );

     event Deposit(address indexed user, uint256 indexed poolId, uint256 amount);

    event RequestUnstake(
        address indexed user,
        uint256 indexed poolId,
        uint256 amount
    );

    event Withdraw(
        address indexed user,
        uint256 indexed poolId,
        uint256 amount,
        uint256 indexed blockNumber
    );

    event Claim(
        address indexed user,
        uint256 indexed poolId,
        uint256 MetaNodeReward
    );






    modifier checkPid(uint256 _pid) {
        require(_pid < pool.length, "invalid pid");
        _;
    }

    modifier whenNotClaimPaused() {
        require(!claimPaused, "claim is paused");
        _;
    }

    modifier whenNotWithdrawPaused() {
        require(!withdrawPaused, "withdraw is paused");
        _;
    }
    




    function initialize(IERC20 _MetaNode,uint256 _startBlock,uint256 _endBlock,uint256 _MetaNodePerBlock) public initializer {
        require(
            _startBlock <= _endBlock && _MetaNodePerBlock > 0,
            "invalid parameters"
        );
        //初始化角色分配
        __AccessControl_init();
        //初始化UUPS
        __UUPSUpgradeable_init();

        // 设置默认管理员
        _grantRole(DEFAULT_ADMIN_ROLE, msg.sender);
        //upgrade管理员
        _grantRole(UPGRADE_ROLE, msg.sender);
        //admin管理员
        _grantRole(ADMIN_ROLE, msg.sender);

        setMetaNode(_MetaNode);

        startBlock = _startBlock;
        endBlock = _endBlock;
        MetaNodePerBlock = _MetaNodePerBlock;
    }

    function _authorizeUpgrade(address newImplementation) internal override onlyRole(UPGRADE_ROLE) {
        //只有管理员可以升级合约
        //在逻辑合约实现
    }

    //设置合约地址
    function setMetaNode(IERC20 _MetaNode) public onlyRole(ADMIN_ROLE){
        MetaNode =_MetaNode;
        emit SetMetaNode(_MetaNode);
    }
    //暂停提现
    function pauseWithdraw() public onlyRole(ADMIN_ROLE){
        require(!withdrawPaused, "withdraw has been already paused");
        
        withdrawPaused = true;

        emit PauseWithdraw();
    }
    function unpauseWithdraw() public onlyRole(ADMIN_ROLE) {
        require(withdrawPaused, "withdraw has been already unpaused");

        withdrawPaused = false;

        emit UnpauseWithdraw();
    }
    //暂停领取
    function pauseClaim() public onlyRole(ADMIN_ROLE) {
        require(!claimPaused, "claim has been already paused");

        claimPaused = true;

        emit PauseClaim();
    }


    function unpauseClaim() public onlyRole(ADMIN_ROLE) {
        require(claimPaused, "claim has been already unpaused");

        claimPaused = false;

        emit UnpauseClaim();
    }
    //更新质押开始区块
    function setStartBlock(uint256 _startBlock) public onlyRole(ADMIN_ROLE){
        require(
            _startBlock <= endBlock,
            "start block must be smaller than end block"
        );

        startBlock = _startBlock;

        emit SetStartBlock(_startBlock);
    }
    //更新质押结束区块
    function setEndBlock(uint256 _endBlock) public onlyRole(ADMIN_ROLE) {
        require(
            startBlock <= _endBlock,
            "start block must be smaller than end block"
        );
        endBlock = _endBlock;
        emit SetEndBlock(_endBlock);
    }
    //更新每个区块的代币奖励
    function setMetaNodePerBlock(uint256 _MetaNodePerBlock)public onlyRole(ADMIN_ROLE){
        require(_MetaNodePerBlock > 0, "invalid parameter");

        MetaNodePerBlock = _MetaNodePerBlock;

        emit SetMetaNodePerBlock(_MetaNodePerBlock);
    }
    //添加质押池 _unstakeLockedBlocks 解压需要等待的区块数
    function addPool(address _stTokenAddress,uint256 _poolWeight,uint256 _minDepositAmount,uint256 _unstakeLockedBlocks,bool _withUpdate) public onlyRole(ADMIN_ROLE){
        // Default the first pool to be ETH pool, so the first pool must be added with stTokenAddress = address(0x0)
        //默认第一个质押池是ETH,第一个池子添加stTokenAddress = address(0x0)
        if (pool.length > 0) {
            //不是第一个池子
             require(_stTokenAddress != address(0x0),"invalid staking token address");
        }else{
             require(_stTokenAddress == address(0x0),"invalid staking token address");
        }
        // allow the min deposit amount equal to 0
        //require(_minDepositAmount > 0, "invalid min deposit amount");
        require(_unstakeLockedBlocks > 0, "invalid withdraw locked blocks");
        require(block.number < endBlock, "Already ended");
        //是否更新池子的收益
        if (_withUpdate) {
            massUpdatePools();
        }

        uint256 lastRewardBlock = block.number > startBlock ? block.number : startBlock;
       //更新总权重
        totalPoolWeight = totalPoolWeight + _poolWeight;


        pool.push(
            Pool({
                //地址
                stTokenAddress: _stTokenAddress,
                //权重
                poolWeight: _poolWeight,
                //最后计算奖励区块
                lastRewardBlock: lastRewardBlock,
                //奖励累计数量
                accMetaNodePerST: 0,
                //总质押量
                stTokenAmount: 0,
                //最小质押数量
                minDepositAmount: _minDepositAmount,
                //解除质押的锁定区块数
                unstakeLockedBlocks: _unstakeLockedBlocks
            })
        );

        emit AddPool(
            _stTokenAddress,
            _poolWeight,
            lastRewardBlock,
            _minDepositAmount,
            _unstakeLockedBlocks
        );



    }
    

    /**
     * @notice Update reward variables for all pools. Be careful of gas spending
     */
    //更新所有的质押池子
    function massUpdatePools() public {
        uint256 length = pool.length;
        for (uint256 pid = 0; pid < length; pid++) {
            updatePool(pid);
        }
    }


    //更新质押池最小质押数量 和 解除质押的锁定区块数
    function updatePool(uint256 _pid,uint256 _minDepositAmount,uint256 _unstakeLockedBlocks) public onlyRole(ADMIN_ROLE) checkPid(_pid) {
        pool[_pid].minDepositAmount = _minDepositAmount;
        pool[_pid].unstakeLockedBlocks = _unstakeLockedBlocks;

        emit UpdatePoolInfo(_pid, _minDepositAmount, _unstakeLockedBlocks);
    }


    //设置质押池的权重
    function setPoolWeight(uint256 _pid,uint256 _poolWeight,bool _withUpdate) public onlyRole(ADMIN_ROLE) checkPid(_pid) {
        require(_poolWeight > 0, "invalid pool weight");
        if (_withUpdate) {
            massUpdatePools();
        }

        totalPoolWeight = totalPoolWeight - pool[_pid].poolWeight + _poolWeight;
        pool[_pid].poolWeight = _poolWeight;

        emit SetPoolWeight(_pid, _poolWeight, totalPoolWeight);
    }
    // ************************************** QUERY FUNCTION **************************************

    //查询质押池数量
    function poolLength() external view returns (uint256) {
        return pool.length;
    }
     /**
     * @notice Get pending MetaNode amount of user in pool
     */
    //查询用户待提取的奖励代币数量
    function pendingMetaNode(uint256 _pid, address _user) external view checkPid(_pid) returns (uint256) {
        return pendingMetaNodeByBlockNumber(_pid, _user, block.number);
    }
    /**
     * Get pending MetaNode amount of user by block number in pool
     */
    function pendingMetaNodeByBlockNumber( uint256 _pid, address _user,uint256 _blockNumber) public view checkPid(_pid) returns (uint256) {
        Pool storage pool_ = pool[_pid];
        User storage user_ = user[_pid][_user];
        //质押池总代币数量
        uint256 accMetaNodePerST = pool_.accMetaNodePerST;
        //池子总质押数量
        uint256 stSupply = pool_.stTokenAmount;
        //区块高度  当前区块
        if (_blockNumber > pool_.lastRewardBlock && stSupply != 0) {
            //获取这段时间内的总代币奖励
            uint256 multiplier = getMultiplier(
                pool_.lastRewardBlock,
                _blockNumber
            );
            //乘以池子权重比例 = 池子中的总收益
            uint256 MetaNodeForPool = (multiplier * pool_.poolWeight) / totalPoolWeight;
            //除以池子总质押数量 =每个抵押token可以获取到的奖励代币数量
            accMetaNodePerST = accMetaNodePerST + (MetaNodeForPool * (1 ether)) / stSupply;
        }
        //乘以用户质押数量 - 已经提走的奖励代币 + 用户未提走的代币数量
        return (user_.stAmount * accMetaNodePerST) /(1 ether) - user_.finishedMetaNode +user_.pendingMetaNode;
    }
    //查询用户质押代币数量
    function stakingBalance(uint256 _pid,address _user) external view checkPid(_pid) returns (uint256) {
        return user[_pid][_user].stAmount;
    }

     /**
     * @notice Get the withdraw amount info, including the locked unstake amount and the unlocked unstake amount
     */
    //查询用户提现数量，包括解压和未解压的数量  返回请求数量 ，和 pending数量
    function withdrawAmount(uint256 _pid,address _user)public view checkPid(_pid) 
        returns(uint256 requestAmount, uint256 pendingWithdrawAmount){
        User storage user_ = user[_pid][_user];

        for (uint256 i = 0; i < user_.requests.length; i++) {
            if (user_.requests[i].unlockBlocks <= block.number) {
                pendingWithdrawAmount = pendingWithdrawAmount + user_.requests[i].amount;
            }
            requestAmount = requestAmount + user_.requests[i].amount;
        }
    }


    //结算池子中的收益
    function updatePool(uint256 _pid) public checkPid(_pid) {
        Pool storage pool_ = pool[_pid];

        if (block.number <= pool_.lastRewardBlock) {
            return;
        }
        //奖励乘以权重
        (bool success1, uint256 totalMetaNode) = getMultiplier(pool_.lastRewardBlock,block.number).tryMul(pool_.poolWeight);
        require(success1, "overflow");
        //除以总权 重，获得奖励代币数量
        (success1, totalMetaNode) = totalMetaNode.tryDiv(totalPoolWeight);
        require(success1, "overflow");
        //质押池子总质押代币数量
        uint256 stSupply = pool_.stTokenAmount;
        if (stSupply > 0) {
            //奖励代币乘以10的18次方
            (bool success2, uint256 totalMetaNode_) = totalMetaNode.tryMul(1 ether);
            require(success2, "overflow");
            //除以总的质押代币数量
            (success2, totalMetaNode_) = totalMetaNode_.tryDiv(stSupply);
            require(success2, "overflow");

            //累加计算池子里面的代币数量
            (bool success3, uint256 accMetaNodePerST) = pool_.accMetaNodePerST.tryAdd(totalMetaNode_);
            require(success3, "overflow");
            pool_.accMetaNodePerST = accMetaNodePerST;
        }

        pool_.lastRewardBlock = block.number;

        emit UpdatePool(_pid, pool_.lastRewardBlock, totalMetaNode);
    }

 
    //计算区块from到to的代币奖励数量
    function getMultiplier(uint256 _from,uint256 _to) public view returns (uint256 multiplier) {
        require(_from <= _to, "invalid block");
        if (_from < startBlock) {
            _from = startBlock;
        }
        if (_to > endBlock) {
            _to = endBlock;
        }
        require(_from <= _to, "end block must be greater than start block");
        bool success;
        //总区块高度乘以每个区块高度奖励数量
        (success, multiplier) = (_to - _from).tryMul(MetaNodePerBlock);
        require(success, "multiplier overflow");
    }
    //质押以太坊
    function depositETH() public payable  whenNotPaused{
        Pool storage pool_=pool[ETH_PID];
        require(
            pool_.stTokenAddress == address(0x0),
            "invalid staking token address"
        );

        uint256 _amount = msg.value;
        require(
            _amount >= pool_.minDepositAmount,
            "deposit amount is too small"
        );

        _deposit(ETH_PID, _amount);
    }
    /**
     * @notice Deposit staking token for MetaNode rewards
     * Before depositing, user needs approve this contract to be able to spend or transfer their staking tokens
     *
     * @param _pid       Id of the pool to be deposited to
     * @param _amount    Amount of staking tokens to be deposited
     */
    //质押其他类型代币
    function deposit(uint256 _pid,uint256 _amount) public whenNotPaused checkPid(_pid) {
        require(_pid != 0, "deposit not support ETH staking");
        Pool storage pool_ = pool[_pid];
        require(
            _amount > pool_.minDepositAmount,
            "deposit amount is too small"
        );

        //转移质押ERC20代币 需要提前授权
        if (_amount > 0) {
            IERC20(pool_.stTokenAddress).safeTransferFrom(msg.sender,address(this),
                _amount
            );
        }
        _deposit(_pid, _amount);
    }

     /**
     * @notice Unstake staking tokens
     *
     * @param _pid       Id of the pool to be withdrawn from
     * @param _amount    amount of staking tokens to be withdrawn
     */
    //解压质押的token
    function unstake(uint256 _pid,uint256 _amount) public whenNotPaused checkPid(_pid) whenNotWithdrawPaused {
        Pool storage pool_ = pool[_pid];
        User storage user_ = user[_pid][msg.sender];

        require(user_.stAmount >= _amount, "Not enough staking token balance");
        //更新质押池奖励
        updatePool(_pid);
        //更新用户待领取质押金额
        uint256 pendingMetaNode_ = (user_.stAmount * pool_.accMetaNodePerST) /(1 ether) -user_.finishedMetaNode;

        if (pendingMetaNode_ > 0) {
            user_.pendingMetaNode = user_.pendingMetaNode + pendingMetaNode_;
        }

        if (_amount > 0) {
            //更新用户质押金额
            user_.stAmount = user_.stAmount - _amount;
            //添加解压记录
            user_.requests.push(
                UnstakeRequest({
                    amount: _amount,
                    unlockBlocks: block.number + pool_.unstakeLockedBlocks
                })
            );
        }
        //更新质押池子中质押中金额
        pool_.stTokenAmount = pool_.stTokenAmount - _amount;
        //修改已经分配的质押金额
        //此处有些问题？更新后的质押数量 x 池子中累计产生代币奖励 / 10**18
        user_.finishedMetaNode =(user_.stAmount * pool_.accMetaNodePerST) /(1 ether);

        emit RequestUnstake(msg.sender, _pid, _amount);
    }
    //用户提现
    function withdraw( uint256 _pid) public whenNotPaused checkPid(_pid) whenNotWithdrawPaused {
        //质押池
        Pool storage pool_ = pool[_pid];
        User storage user_ = user[_pid][msg.sender];

        uint256 pendingWithdraw_;
        uint256 popNum_;
        //累计可提现金额
        for (uint256 i = 0; i < user_.requests.length; i++) {

            if (user_.requests[i].unlockBlocks > block.number) {
                break;
            }
            pendingWithdraw_ = pendingWithdraw_ + user_.requests[i].amount;
            popNum_++;
        }
       //清理数据
        for (uint256 i = 0; i < user_.requests.length - popNum_; i++) {
            user_.requests[i] = user_.requests[i + popNum_];
        }
        //删除
        for (uint256 i = 0; i < popNum_; i++) {
            user_.requests.pop();
        }

        if (pendingWithdraw_ > 0) {
            if (pool_.stTokenAddress == address(0x0)) {
                //提现ETH
                _safeETHTransfer(msg.sender, pendingWithdraw_);
            } else {
                //提现ERC20代币
                IERC20(pool_.stTokenAddress).safeTransfer(
                    msg.sender,
                    pendingWithdraw_
                );
            }
        }

        emit Withdraw(msg.sender, _pid, pendingWithdraw_, block.number);
    }


    //提取代币奖励
    function claim(uint256 _pid) public whenNotPaused checkPid(_pid) whenNotClaimPaused {
        Pool storage pool_ = pool[_pid];
        User storage user_ = user[_pid][msg.sender];
        //更新质押池子中代币奖励
        updatePool(_pid);
        //待提取代币数量
        uint256 pendingMetaNode_ = (user_.stAmount * pool_.accMetaNodePerST) /(1 ether) -user_.finishedMetaNode +user_.pendingMetaNode;

        if (pendingMetaNode_ > 0) {
            user_.pendingMetaNode = 0;
            _safeMetaNodeTransfer(msg.sender, pendingMetaNode_);
        }
        //更新已经分配的代币奖励
        user_.finishedMetaNode =(user_.stAmount * pool_.accMetaNodePerST) /(1 ether);

        emit Claim(msg.sender, _pid, pendingMetaNode_);
    }

    //质押代币到池子
    function   _deposit(uint256 _pid, uint256 _amount) internal {
        Pool storage pool_ = pool[_pid];
        User storage user_ = user[_pid][msg.sender];
        //更新质押代币奖励数量
        updatePool(_pid);
        //如果用户已经质押数量大于0
        if (user_.stAmount > 0) {
            // uint256 accST = user_.stAmount.mulDiv(pool_.accMetaNodePerST, 1 ether);
            //奖励代币金额
            (bool success1, uint256 accST) = user_.stAmount.tryMul(pool_.accMetaNodePerST);
            require(success1, "user stAmount mul accMetaNodePerST overflow");
            (success1, accST) = accST.tryDiv(1 ether);
            require(success1, "accST div 1 ether overflow");
            //减去已经分配的代币奖励 accMetaNodePerST是一个累加值，包含所有的奖励
            (bool success2, uint256 pendingMetaNode_) = accST.trySub(user_.finishedMetaNode);
            require(success2, "accST sub finishedMetaNode overflow");
            //更新待领取的代币奖励
            if (pendingMetaNode_ > 0) {
                (bool success3, uint256 _pendingMetaNode) = user_.pendingMetaNode.tryAdd(pendingMetaNode_);
                require(success3, "user pendingMetaNode overflow");
                user_.pendingMetaNode = _pendingMetaNode;
            }
        }
        //更新用户质押金额
        if (_amount > 0) {
            (bool success4, uint256 stAmount) = user_.stAmount.tryAdd(_amount);
            require(success4, "user stAmount overflow");
            user_.stAmount = stAmount;
        }
        //更新质押池子中质押金额
        (bool success5, uint256 stTokenAmount) = pool_.stTokenAmount.tryAdd( _amount);
        require(success5, "pool stTokenAmount overflow");
        pool_.stTokenAmount = stTokenAmount;

        // user_.finishedMetaNode = user_.stAmount.mulDiv(pool_.accMetaNodePerST, 1 ether);
        //更新用户已经分配的代币数量
        (bool success6, uint256 finishedMetaNode) = user_.stAmount.tryMul(pool_.accMetaNodePerST);
        require(success6, "user stAmount mul accMetaNodePerST overflow");

        (success6, finishedMetaNode) = finishedMetaNode.tryDiv(1 ether);
        require(success6, "finishedMetaNode div 1 ether overflow");
        //已经分配的奖励代币数量
        user_.finishedMetaNode = finishedMetaNode;

        emit Deposit(msg.sender, _pid, _amount);
    }

    //转移mateNode代币
    function _safeMetaNodeTransfer(address _to, uint256 _amount) internal {
        uint256 MetaNodeBal = MetaNode.balanceOf(address(this));

        if (_amount > MetaNodeBal) {
            MetaNode.transfer(_to, MetaNodeBal);
        } else {
            MetaNode.transfer(_to, _amount);
        }
    }

    //转移ETH
    function _safeETHTransfer(address _to, uint256 _amount) internal {
        (bool success, bytes memory data) = address(_to).call{value: _amount}("");

        require(success, "ETH transfer call failed");
        if (data.length > 0) {
            require(
                abi.decode(data, (bool)),
                "ETH transfer operation did not succeed"
            );
        }
    }



}